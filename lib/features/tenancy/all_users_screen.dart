import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'data/tenancy_repo.dart';

String _orgName(Map<String, dynamic> m) {
  final t = m['tenants'];
  if (t is Map) return (t['name'] ?? '').toString();
  return '';
}

/// Platform super admin: every user on the platform, in every organization.
/// Search by name or email, then open any profile.
/// Gated by the super admin entry point and by RLS on the server.
class AllUsersScreen extends StatefulWidget {
  const AllUsersScreen({super.key});

  @override
  State<AllUsersScreen> createState() => _AllUsersScreenState();
}

class _AllUsersScreenState extends State<AllUsersScreen> {
  final _search = TextEditingController();
  Timer? _deb;
  List<Map<String, dynamic>>? _users;
  Map<String, List<Map<String, dynamic>>> _orgs = const {};
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _deb?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _changed() {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 350), _load);
  }

  Future<void> _load() async {
    try {
      final users =
          await TenancyRepository.fetchAllProfiles(query: _search.text);
      final orgs = await TenancyRepository.fetchMembershipsFor(
          [for (final u in users) u['id'] as String]);
      if (!mounted) return;
      setState(() {
        _users = users;
        _orgs = orgs;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _users ??= const [];
        _failed = _users!.isEmpty;
      });
    }
  }

  String _orgLine(S s, String userId) {
    final list = _orgs[userId] ?? const <Map<String, dynamic>>[];
    if (list.isEmpty) return s.t('no_organizations');
    return [
      for (final m in list) '${_orgName(m)} (${m['status'] ?? ''})'
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final users = _users;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('all_users_label'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                hintText: s.t('search_users'),
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (_) => _changed(),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: users == null
                  ? const Center(child: CircularProgressIndicator())
                  : users.isEmpty
                      ? ListView(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(32),
                              child: Text(
                                s.t(_failed
                                    ? 'generic_error'
                                    : 'no_users_found'),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.only(bottom: 24),
                          itemCount: users.length,
                          itemBuilder: (context, i) {
                            final u = users[i];
                            final name = (u['full_name'] ?? '').toString();
                            final email = (u['email'] ?? '').toString();
                            final id = u['id'] as String;
                            final status = (u['status'] ?? '').toString();
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  child: Text(
                                    name.trim().isEmpty
                                        ? '?'
                                        : name.trim().substring(0, 1).toUpperCase(),
                                  ),
                                ),
                                title: Text(name.trim().isEmpty ? email : name),
                                subtitle: Text(
                                  '$email'
                                  '${status.isEmpty ? '' : ' · $status'}\n'
                                  '${_orgLine(s, id)}',
                                ),
                                isThreeLine: true,
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => _UserDetailScreen(
                                      user: u,
                                      orgs: _orgs[id] ?? const [],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UserDetailScreen extends StatelessWidget {
  const _UserDetailScreen({required this.user, required this.orgs});

  final Map<String, dynamic> user;
  final List<Map<String, dynamic>> orgs;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final rows = <MapEntry<String, String>>[
      MapEntry(s.t('full_name'), (user['full_name'] ?? '').toString()),
      MapEntry(s.t('email'), (user['email'] ?? '').toString()),
      MapEntry(s.t('phone_label'), (user['phone'] ?? '').toString()),
      MapEntry(s.t('status_label'), (user['status'] ?? '').toString()),
      MapEntry(s.t('country'), (user['country'] ?? '').toString()),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(s.t('user_details'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final r in rows)
            if (r.value.isNotEmpty)
              ListTile(
                dense: true,
                title: Text(r.key),
                subtitle: Text(r.value),
              ),
          if (orgs.isEmpty)
            ListTile(
              dense: true,
              title: Text(s.t('organizations_label')),
              subtitle: Text(s.t('no_organizations')),
            )
          else
            for (final m in orgs)
              ListTile(
                dense: true,
                leading: const Icon(Icons.business),
                title: Text(_orgName(m)),
                subtitle: Text('${m['status'] ?? ''}'),
              ),
        ],
      ),
    );
  }
}
