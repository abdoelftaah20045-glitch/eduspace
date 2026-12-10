import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/tenant.dart';
import 'data/admin_cache.dart';

/// Admin: invite people by email (A05). When an invited email signs in it
/// becomes an active member automatically. Needs part63 SQL.
class AdminInvitesScreen extends StatefulWidget {
  const AdminInvitesScreen({super.key});

  @override
  State<AdminInvitesScreen> createState() => _AdminInvitesScreenState();
}

class _AdminInvitesScreenState extends State<AdminInvitesScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  List<Map<String, dynamic>>? _items;
  bool _missing = false;


  @override
  void initState() {
    super.initState();
    _warm();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// Shows the last saved invites straight away, before the network answers.
  Future<void> _warm() async {
    if (_items != null) return;
    final saved = await AdminCache.load('invites');
    if (!mounted || _items != null) return;
    if (saved.isNotEmpty) setState(() => _items = saved);
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('invitations')
          .select()
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(200);
      final items = List<Map<String, dynamic>>.from(rows);
      AdminCache.save('invites', items);
      if (mounted) {
        setState(() {
          _items = items;
          _missing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          // A saved list beats an error screen.
          final hadCache = _items != null;
          _items ??= const [];
          _missing = !hadCache;
        });
      }
    }
  }

  Future<void> _add() async {
    final email = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).t('iv_by_email')),
        content: TextField(
          controller: email,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: S.of(context).t('email')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(S.of(context).t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(S.of(context).t('iv_invite'))),
        ],
      ),
    );
    final e = email.text.trim().toLowerCase();
    if (ok != true || !e.contains('@')) return;
    try {
      await _c.from('invitations').insert({
        'tenant_id': TenantContext.id,
        'email': e,
        'invited_by': _c.auth.currentUser?.id,
      });
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(S.of(context).t('generic_error'))));
      }
    }
  }

  Future<void> _revoke(Map<String, dynamic> i) async {
    try {
      final done = await _c
          .from('invitations')
          .update({'status': 'revoked'})
          .eq('id', i['id'])
          .select('id');
      if ((done as List).isEmpty) throw Exception('invitation not revoked');
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(S.of(context).t('generic_error'))));
      }
    }
  }

  String _label(String st) {
    if (st == 'accepted') return S.of(context).t('iv_accepted');
    if (st == 'revoked') return S.of(context).t('iv_revoked');
    return S.of(context).t('iv_pending');
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('admin_invites')),
        actions: [
          IconButton(
              onPressed: _missing ? null : _add, icon: const Icon(Icons.add)),
        ],
      ),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty && !_missing
              ? Center(child: Text(s.t('no_items')))
          : _missing
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(S.of(context).t('iv_sql')),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
                    itemCount: items.length,
                    itemBuilder: (context, k) {
                      final i = items[k];
                      final st = '${i['status']}';
                      final d = DateTime.tryParse('${i['created_at']}')
                          ?.toLocal();
                      return Card(
                        child: ListTile(
                          title: Text('${i['email']}'),
                          subtitle: Text(
                              '${_label(st)}${d == null ? '' : ' · ${DateFormat('d MMM', s.locale.languageCode).format(d)}'}'),
                          trailing: st == 'pending'
                              ? TextButton(
                                  onPressed: () => _revoke(i),
                                  child: Text(S.of(context).t('iv_revoke')))
                              : null,
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
