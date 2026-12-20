import 'dart:async';

import 'data/admin_repo.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/disk_cache.dart';
import '../../core/l10n.dart';
import '../../core/re_auth.dart';
import '../../core/tenant.dart';
import '../../core/widgets.dart';
import 'data/admin_tools_repo.dart';
import 'role_permissions_section.dart';

/// Team and roles (A06/A12): list the organization's staff and
/// grant or remove tenant roles (admin, content manager, instructor).
class AdminTeamScreen extends StatefulWidget {
  const AdminTeamScreen({super.key});

  @override
  State<AdminTeamScreen> createState() => _AdminTeamScreenState();
}

class _AdminTeamScreenState extends State<AdminTeamScreen> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _roles = const [];
  // user_id -> set of role ids
  Map<String, Set<String>> _assigned = {};
  Map<String, Map<String, dynamic>> _profiles = {};
  List<Map<String, dynamic>> _found = const [];
  bool _loading = true;
  bool _failed = false;
  // True when the list on screen is the copy saved on the device because the
  // live load failed. Roles and members are a permission surface: an admin
  // reading a saved copy as if it were live could grant or revoke on a
  // person who has already changed. The strip says so and retries on tap.
  bool _stale = false;
  Timer? _deb;
  // The search runs on every keystroke. Two answers can come back out of order
  // on a slow connection, and the older one would then paint over the newer:
  // type "ahm" fast and the results for "ah" can land last. Only the newest
  // request is allowed to write the list.
  int _findSeq = 0;

  SupabaseClient get _c => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  /// Shows the last saved roles and members straight away, before the network
  /// answers. Roles, their members and each member's name are saved as flat
  /// rows so the saved screen reads the same as the live one.
  Future<void> _warm() async {
    if (_roles.isNotEmpty) return;
    final saved = await DiskCache.load('team_roles');
    if (!mounted || _roles.isNotEmpty) return;
    if (saved.isEmpty) return;
    final roles = <Map<String, dynamic>>[];
    final assigned = <String, Set<String>>{};
    final profiles = <String, Map<String, dynamic>>{};
    for (final r in saved) {
      if (r['kind'] == 'role') {
        roles.add({'id': r['id'], 'name': r['name']});
      } else {
        final uid = '${r['id']}';
        profiles.putIfAbsent(
            uid,
            () => {
                  'id': uid,
                  'full_name': r['name'],
                  'email': r['email'],
                });
        assigned.putIfAbsent(uid, () => <String>{}).add('${r['role']}');
      }
    }
    setState(() {
      _roles = roles;
      _assigned = assigned;
      _profiles = profiles;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _deb?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final tid = TenantContext.id;
      final roles = List<Map<String, dynamic>>.from(await _c
          .from('roles')
          .select('id, name')
          .eq('tenant_id', tid)
          .order('name'));
      final ids = roles.map((r) => r['id']).toList();
      final assigned = <String, Set<String>>{};
      if (ids.isNotEmpty) {
        final ur = await _c
            .from('user_roles')
            .select('user_id, role_id')
            .inFilter('role_id', ids);
        for (final r in ur) {
          assigned
              .putIfAbsent(r['user_id'] as String, () => <String>{})
              .add(r['role_id'] as String);
        }
      }
      final profiles = <String, Map<String, dynamic>>{};
      if (assigned.isNotEmpty) {
        final ps = await _c
            .from('profiles')
            .select('id, full_name, email')
            .inFilter('id', assigned.keys.toList());
        for (final p in ps) {
          profiles[p['id'] as String] = Map<String, dynamic>.from(p);
        }
      }
      final flat = <Map<String, dynamic>>[
        for (final r in roles) {'kind': 'role', 'id': r['id'], 'name': r['name']},
        for (final e in assigned.entries)
          for (final rid in e.value)
            {
              'kind': 'member',
              'id': e.key,
              'name': profiles[e.key]?['full_name'],
              'email': profiles[e.key]?['email'],
              'role': rid,
            },
      ];
      DiskCache.save('team_roles', flat);
      if (!mounted) return;
      setState(() {
        _roles = roles;
        _assigned = assigned;
        _profiles = profiles;
        _loading = false;
        _failed = false;
        _stale = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          // Keep the saved copy rather than an error screen, but say that is
          // what it is.
          _failed = _roles.isEmpty;
          _stale = _roles.isNotEmpty;
          _loading = false;
        });
      }
    }
  }

  /// Waits for a pause in typing before asking the server, the same 350 ms the
  /// other search screens use, so one word is one query and not one per letter.
  void _searchChanged() {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 350), _find);
  }

  Future<void> _find() async {
    if (!mounted) return;
    final seq = ++_findSeq;
    final q = _search.text.trim().replaceAll(RegExp(r'[,()%]'), '');
    if (q.isEmpty) {
      setState(() => _found = const []);
      return;
    }
    try {
      final r = await _c
          .from('profiles')
          .select('id, full_name, email, tenant_memberships!user_id!inner(tenant_id)')
          .eq('tenant_memberships.tenant_id', TenantContext.id)
          .or('full_name.ilike.%$q%,email.ilike.%$q%')
          .limit(10);
      if (mounted && seq == _findSeq) {
        setState(() => _found = List<Map<String, dynamic>>.from(r));
      }
    } catch (_) {}
  }

  Future<void> _toggle(String userId, String roleId, String roleName,
      bool grant) async {
    final s = S.of(context);
    // Roles and permissions are a sensitive change (S49).
    if (!await ReAuth.confirm(context)) return;
    if (!mounted) return;
    try {
      if (grant) {
        await _c
            .from('user_roles')
            .insert({'user_id': userId, 'role_id': roleId});
      } else {
        // Revoking a role is a permission change: a filtered delete answers
        // success, and the screen would show the role as gone while the user
        // keeps it.
        final done = await _c
            .from('user_roles')
            .delete()
            .eq('user_id', userId)
            .eq('role_id', roleId)
            .select('user_id');
        if ((done as List).isEmpty) throw Exception('role not revoked');
      }
      AdminRepository.forgetRoles();
      await AdminToolsRepository.log(grant ? 'role.grant' : 'role.revoke',
          entity: 'user', entityId: userId, details: {'role': roleName});
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    }
  }

  String _roleLabel(S s, String name) {
    final k = 'role_$name';
    final t = s.t(k);
    return t == k ? name : t;
  }

  Widget _userCard(S s, String id, Map<String, dynamic> p) {
    final mine = _assigned[id] ?? <String>{};
    final name = (p['full_name'] as String?)?.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text((name == null || name.isEmpty) ? '-' : name,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            Text((p['email'] ?? '').toString(),
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: _roles.map((r) {
                final rid = r['id'] as String;
                final on = mine.contains(rid);
                return FilterChip(
                  label: Text(_roleLabel(s, r['name'] as String)),
                  selected: on,
                  onSelected: (v) =>
                      _toggle(id, rid, r['name'] as String, v),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('team_roles'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
              ? Center(child: Text(s.t('generic_error')))
              : RefreshIndicator(onRefresh: _load, child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                  children: [
                    if (_stale) SavedCopyBar(onRetry: _load),
                    TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        hintText: s.t('team_find_hint'),
                        prefixIcon: const Icon(Icons.person_search_outlined),
                      ),
                      onChanged: (_) => _searchChanged(),
                    ),
                    const SizedBox(height: 8),
                    ..._found.map((p) => _userCard(s, p['id'] as String, p)),
                    if (_found.isNotEmpty) const Divider(height: 24),
                    const RolePermissionsSection(),
                    Text(s.t('team_current'),
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (_assigned.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(child: Text(s.t('team_empty'))),
                      ),
                    ..._assigned.keys.map((id) => _userCard(
                        s, id, _profiles[id] ?? <String, dynamic>{})),
                  ],
                )),
    );
  }
}
