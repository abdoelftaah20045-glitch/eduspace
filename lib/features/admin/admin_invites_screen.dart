import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/tenant.dart';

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

  bool get _ar => S.of(context).locale.languageCode == 'ar';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('invitations')
          .select()
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(200);
      if (mounted) {
        setState(() {
          _items = List<Map<String, dynamic>>.from(rows);
          _missing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _items = const [];
          _missing = true;
        });
      }
    }
  }

  Future<void> _add() async {
    final email = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_ar ? 'دعوة بالإيميل' : 'Invite by email'),
        content: TextField(
          controller: email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(_ar ? 'إلغاء' : 'Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_ar ? 'دعوة' : 'Invite')),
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
      await _c
          .from('invitations')
          .update({'status': 'revoked'}).eq('id', i['id']);
      await _load();
    } catch (_) {}
  }

  String _label(String st) {
    if (_ar) {
      return st == 'accepted'
          ? 'تم القبول'
          : st == 'revoked'
              ? 'ملغاة'
              : 'في الانتظار';
    }
    return st;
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
          ? const SizedBox.shrink()
          : _missing
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_ar
                        ? 'الميزة تحتاج تشغيل ملف SQL الخاص بالدعوات أولاً.'
                        : 'Run the invitations SQL file first.'),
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
                                  child: Text(_ar ? 'إلغاء' : 'Revoke'))
                              : null,
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
