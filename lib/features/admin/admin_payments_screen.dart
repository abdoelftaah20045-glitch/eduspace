import '../../core/admin_search.dart';
import '../../core/search_norm.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/attachment_viewer.dart';
import '../../core/l10n.dart';
import '../../core/re_auth.dart';
import '../../core/tenant.dart';
import '../tenancy/data/tenancy_repo.dart';
import '../tenancy/limit_messages.dart';
import 'data/admin_cache.dart';
import 'data/admin_repo.dart';

SupabaseClient get _c => Supabase.instance.client;

/// Admin: payment requests (approve/reject), coupons and payment instructions.
class AdminPaymentsScreen extends StatefulWidget {
  const AdminPaymentsScreen({super.key});

  @override
  State<AdminPaymentsScreen> createState() => _AdminPaymentsScreenState();
}

class _AdminPaymentsScreenState extends State<AdminPaymentsScreen> {
  /// Coupons are the platform owner's (0093), so the tab is not offered to an
  /// organization's admin. It starts closed and appears only once the server
  /// says this account is the owner: showing it first meant every admin saw a
  /// tab of the owner's coupons until the check came back, and kept it for
  /// good when the check failed.
  bool _owner = false;

  @override
  void initState() {
    super.initState();
    AdminRepository.isPlatformOwner().then((v) {
      if (mounted && v != _owner) setState(() => _owner = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tabs = <Widget>[
      Tab(text: s.t('admin_pay_requests')),
      if (_owner) Tab(text: s.t('pay_coupon')),
      Tab(text: s.t('pay_how')),
      Tab(text: s.t('admin_subs')),
    ];
    final views = <Widget>[
      const _RequestsTab(),
      if (_owner) const _CouponsTab(),
      const _InstructionsTab(),
      const _SubsTab(),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s.t('admin_payments')),
          bottom: TabBar(tabs: tabs),
        ),
        body: TabBarView(children: views),
      ),
    );
  }
}

class _RequestsTab extends StatefulWidget {
  const _RequestsTab();
  @override
  State<_RequestsTab> createState() => _RequestsTabState();
}

class _RequestsTabState extends State<_RequestsTab> {
  List<Map<String, dynamic>> _rows = [];
  String _q = '';
  bool _loading = true;
  bool _error = false;
  String _errText = '';

  @override
  void initState() {
    super.initState();
    _load();
    _warm();
  }

  /// Shows the last saved list straight away, before the network answers.
  Future<void> _warm() async {
    final saved = await AdminCache.load('payments');
    if (!mounted || _rows.isNotEmpty) return;
    if (saved.isNotEmpty) setState(() => _rows = saved);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final rows = await _c
          .from('payment_requests')
          .select(
              'id, amount, coupon_code, receipt_path, note, status, admin_note, created_at, user_id, courses(title)')
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(100)
          .timeout(const Duration(seconds: 20));
      final ids = rows.map((r) => r['user_id']).toSet().toList();
      final names = <String, String>{};
      if (ids.isNotEmpty) {
        final ps = await _c
            .from('profiles')
            .select('id, full_name, email')
            .inFilter('id', ids)
            .timeout(const Duration(seconds: 20));
        for (final p in ps) {
          names[p['id'] as String] =
              (p['full_name'] ?? p['email'] ?? '').toString();
        }
      }
      _rows = [
        for (final r in rows)
          {...Map<String, dynamic>.from(r), 'who': names[r['user_id']] ?? ''}
      ];
      AdminCache.save('payments', _rows);
    } catch (e) {
      _error = true;
      _errText = e.toString();
      if (_errText.length > 200) _errText = _errText.substring(0, 200);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _receipt(String path) async {
    // Read both before the await: a refused or timed-out signed URL used to
    // leave a tap that looked like a dead button.
    final failed = S.of(context).t('generic_error');
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final url = await _c.storage.from('receipts').createSignedUrl(path, 600);
      if (!mounted) return;
      // A payment receipt is private: read it in the app, not a browser.
      openAttachment(context, url: url, title: path.split('/').last);
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  Future<void> _decide(String id, bool ok) async {
    final s = S.of(context);
    final note = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ok ? s.t('admin_pay_approve') : s.t('admin_pay_reject')),
        content: TextField(
            controller: note,
            decoration: InputDecoration(labelText: s.t('pay_note'))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('save'))),
        ],
      ),
    );
    if (go != true) {
      note.dispose();
      return;
    }
    try {
      await _c.rpc('review_payment', params: {
        'p_id': id,
        'p_approve': ok,
        'p_note': note.text.trim(),
      });
      // The admin needs to see that the decision landed.
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('done'))));
      }
    } catch (e) {
      if (mounted) {
        final t = '$e'.replaceAll('\n', ' ');
        final hitLimit = TenancyRepository.limitKind(e).isNotEmpty;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(hitLimit
                // The approval rolled back with the enrollment, so the request
                // is still pending. Say that instead of leaving it ambiguous.
                ? '${limitOrGeneric(context, e)} ${s.t('pay_still_pending')}'
                : '${s.t('generic_error')} ${t.length > 120 ? t.substring(0, 120) : t}')));
      }
    } finally {
      note.dispose();
    }
    _load();
  }

  Future<void> _refund(String id) async {
    final s = S.of(context);
    // Money leaves the organization here, so re-authenticate first (S49).
    if (!await ReAuth.confirm(context)) return;
    if (!mounted) return;
    final note = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('admin_pay_refund')),
        content: TextField(
            controller: note,
            decoration: InputDecoration(labelText: s.t('pay_note'))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('admin_pay_refund'))),
        ],
      ),
    );
    if (go != true) return;
    try {
      await _c.rpc('refund_payment',
          params: {'p_id': id, 'p_reason': note.text.trim()});
    } catch (e) {
      if (mounted) {
        final t = '$e';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '${s.t('pay_sql_needed')}\n${t.length > 120 ? t.substring(0, 120) : t}')));
      }
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_errText.isEmpty ? s.t('generic_error') : _errText,
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          TextButton(onPressed: _load, child: Text(s.t('retry'))),
        ]),
      ));
    }
    if (_rows.isEmpty) return Center(child: Text(s.t('admin_pay_none')));
    final shown = _rows.where((r) => matchesAny(_q, r)).toList();
    return Column(children: [
      AdminSearchField(onChanged: (v) => setState(() => _q = v)),
      Expanded(child: RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final r = shown[i];
          final pending = r['status'] == 'pending';
          final course = (r['courses'] is Map) ? r['courses']['title'] : '';
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${r['who']}',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('$course'),
                  Text(
                      '${(r['amount'] as num).toStringAsFixed(2)}'
                      '${r['coupon_code'] != null ? '  ·  ${r['coupon_code']}' : ''}'),
                  if ((r['note'] ?? '').toString().isNotEmpty)
                    Text('${r['note']}'),
                  const SizedBox(height: 4),
                  Text(s.t('pay_status_${r['status']}'),
                      style: Theme.of(context).textTheme.bodySmall),
                  Wrap(spacing: 8, children: [
                    if (r['receipt_path'] != null)
                      TextButton.icon(
                          onPressed: () => _receipt(r['receipt_path']),
                          icon: const Icon(Icons.receipt_long),
                          label: Text(s.t('admin_pay_receipt'))),
                    if (r['status'] == 'approved')
                      OutlinedButton(
                          onPressed: () => _refund(r['id']),
                          child: Text(s.t('admin_pay_refund'))),
                    if (pending) ...[
                      FilledButton(
                          onPressed: () => _decide(r['id'], true),
                          child: Text(s.t('admin_pay_approve'))),
                      OutlinedButton(
                          onPressed: () => _decide(r['id'], false),
                          child: Text(s.t('admin_pay_reject'))),
                    ],
                  ]),
                ],
              ),
            ),
          );
        },
      ),
    )),
    ]);
  }
}

class _CouponsTab extends StatefulWidget {
  const _CouponsTab();
  @override
  State<_CouponsTab> createState() => _CouponsTabState();
}

class _CouponsTabState extends State<_CouponsTab> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('coupons')
          .select()
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 20));
      _rows = [for (final r in rows) Map<String, dynamic>.from(r)];
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _add() async {
    final s = S.of(context);
    final code = TextEditingController();
    final pct = TextEditingController();
    final max = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('admin_coupon_new')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: code,
              decoration: InputDecoration(labelText: s.t('pay_coupon'))),
          TextField(
              controller: pct,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: s.t('admin_coupon_pct'))),
          TextField(
              controller: max,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: s.t('admin_coupon_max'))),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('save'))),
        ],
      ),
    );
    final p = double.tryParse(pct.text.trim());
    if (ok != true || code.text.trim().isEmpty || p == null) return;
    try {
      await _c.from('coupons').insert({
        'tenant_id': TenantContext.id,
        'code': code.text.trim(),
        'percent_off': p.clamp(0, 100),
        'max_uses': int.tryParse(max.text.trim()),
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('pay_sql_needed'))));
      }
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return Scaffold(
      floatingActionButton:
          FloatingActionButton(onPressed: _add, child: const Icon(Icons.add)),
      body: ListView(
        children: [
          for (final r in _rows)
            ListTile(
              leading: const Icon(Icons.local_offer_outlined),
              title: Text('${r['code']}  ·  ${r['percent_off'] ?? 0}%'),
              subtitle: Text('${r['uses']}/${r['max_uses'] ?? '∞'}'),
              trailing: Switch(
                value: r['active'] == true,
                onChanged: (v) async {
                  try {
                    final done = await _c
                        .from('coupons')
                        .update({'active': v})
                        .eq('id', r['id'])
                        .select('id');
                    if ((done as List).isEmpty) {
                      throw Exception('coupon not updated');
                    }
                  } catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(S.of(context).t('generic_error'))));
                  }
                  if (!context.mounted) return;
                  _load();
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _InstructionsTab extends StatefulWidget {
  const _InstructionsTab();
  @override
  State<_InstructionsTab> createState() => _InstructionsTabState();
}

class _InstructionsTabState extends State<_InstructionsTab> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _c
        .from('tenant_settings')
        .select('setting_value')
        .eq('tenant_id', TenantContext.id)
        .eq('setting_key', 'payment_instructions')
        .maybeSingle()
        .then((row) {
      final v = row?['setting_value'];
      if (v is Map && mounted) _text.text = (v['text'] ?? '').toString();
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        TextField(
            controller: _text,
            maxLines: 6,
            decoration: InputDecoration(
                labelText: s.t('pay_how'),
                helperText: s.t('admin_pay_instr_hint'),
                border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () async {
            String msg;
            try {
              await _c.from('tenant_settings').upsert({
                'tenant_id': TenantContext.id,
                'setting_key': 'payment_instructions',
                'setting_value': {'text': _text.text.trim()},
              });
              msg = s.t('saved_ok');
            } catch (_) {
              msg = s.t('generic_error');
            }
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(msg)));
            }
          },
          child: Text(s.t('save')),
        ),
      ]),
    );
  }
}

class _SubsTab extends StatefulWidget {
  const _SubsTab();
  @override
  State<_SubsTab> createState() => _SubsTabState();
}

class _SubsTabState extends State<_SubsTab> {
  List<Map<String, dynamic>> _plans = [];
  List<Map<String, dynamic>> _subs = [];
  bool _loading = true;
  String _err = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      // Plans and subscriptions are independent: ask for both together.
      final fPlans = _c
          .from('subscription_plans')
          .select('id, name, months, price, currency, active')
          .eq('tenant_id', TenantContext.id)
          .order('created_at');
      final fSubs = _c
          .from('subscriptions')
          .select('id, status, ends_at, user_id, subscription_plans(name)')
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(100);
      final plans = await fPlans;
      final subs = await fSubs;
      final ids = subs.map((r) => r['user_id']).toSet().toList();
      final names = <String, String>{};
      if (ids.isNotEmpty) {
        final ps = await _c
            .from('profiles')
            .select('id, full_name, email')
            .inFilter('id', ids);
        for (final p in ps) {
          names[p['id'] as String] =
              (p['full_name'] ?? p['email'] ?? '').toString();
        }
      }
      _plans = [for (final r in plans) Map<String, dynamic>.from(r)];
      _subs = [
        for (final r in subs)
          {...Map<String, dynamic>.from(r), 'who': names[r['user_id']] ?? ''}
      ];
    } catch (e) {
      final t = '$e';
      _err = t.length > 200 ? t.substring(0, 200) : t;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _addPlan() async {
    final s = S.of(context);
    final name = TextEditingController();
    final months = TextEditingController(text: '1');
    final price = TextEditingController(text: '0');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('admin_plan_add')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: name,
              decoration: InputDecoration(labelText: s.t('admin_plan_name'))),
          TextField(
              controller: months,
              keyboardType: TextInputType.number,
              decoration:
                  InputDecoration(labelText: s.t('admin_plan_months'))),
          TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: s.t('admin_plan_price'))),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('save'))),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    try {
      await _c.from('subscription_plans').insert({
        'tenant_id': TenantContext.id,
        'name': name.text.trim(),
        'months': int.tryParse(months.text.trim()) ?? 1,
        'price': double.tryParse(price.text.trim()) ?? 0,
      });
    } catch (e) {
      _toast('$e');
    }
    _load();
  }

  Future<void> _grant(Map<String, dynamic> plan) async {
    final s = S.of(context);
    final email = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${s.t('admin_plan_grant')}: ${plan['name']}'),
        content: TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: s.t('email'))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('admin_plan_grant'))),
        ],
      ),
    );
    if (ok != true || email.text.trim().isEmpty) return;
    try {
      await _c.rpc('grant_subscription',
          params: {'p_email': email.text.trim(), 'p_plan': plan['id']});
    } catch (e) {
      _toast('${s.t('pay_sql_needed')} $e');
    }
    _load();
  }

  Future<void> _cancel(Map<String, dynamic> r) async {
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('sub_cancel_q')),
        content: Text('${r['who']}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('sub_cancel_do'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _c.rpc('cancel_subscription', params: {'p_id': r['id']});
    } catch (e) {
      _toast('$e');
    }
    _load();
  }

  String _planName(Map<String, dynamic> r) {
    final p = r['subscription_plans'];
    return p is Map ? '${p['name'] ?? ''}' : '';
  }

  String _statusLabel(S s, String st) {
    if (st == 'active') return s.t('status_active');
    if (st == 'canceled' || st == 'cancelled') return s.t('status_cancelled');
    if (st == 'expired') return s.t('sub_status_expired');
    if (st == 'pending') return s.t('status_pending');
    return st;
  }

  String _endsLabel(Map<String, dynamic> r) {
    final t = DateTime.tryParse('${r['ends_at']}');
    if (t == null) return '';
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }

  String _planLine(Map<String, dynamic> p) {
    final cur = '${p['currency'] ?? ''}'.trim();
    return '${p['months']} ${S.of(context).t('admin_plan_months')} · '
        '${p['price']}${cur.isEmpty ? '' : ' $cur'}';
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m.length > 160 ? m.substring(0, 160) : m)));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_err.isNotEmpty) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_err, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(s.t('pay_sql_needed'), textAlign: TextAlign.center),
          TextButton(onPressed: _load, child: Text(s.t('retry'))),
        ]),
      ));
    }
    return ListView(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16), children: [
      Row(children: [
        Expanded(
            child: Text(s.t('admin_plans'),
                style: const TextStyle(fontWeight: FontWeight.bold))),
        FilledButton.icon(
            onPressed: _addPlan,
            icon: const Icon(Icons.add),
            label: Text(s.t('admin_plan_add'))),
      ]),
      if (_plans.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(s.t('plans_none'),
              style: const TextStyle(color: Colors.grey)),
        ),
      for (final p in _plans)
        Card(
          child: ListTile(
            title: Text('${p['name']}'),
            subtitle: Text(_planLine(p)),
            trailing: OutlinedButton(
                onPressed: () => _grant(p),
                child: Text(s.t('admin_plan_grant'))),
          ),
        ),
      const SizedBox(height: 12),
      Text(s.t('admin_subs'),
          style: const TextStyle(fontWeight: FontWeight.bold)),
      if (_subs.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(s.t('subs_none'),
              style: const TextStyle(color: Colors.grey)),
        ),
      for (final r in _subs)
        Card(
          child: ListTile(
            title: Text('${r['who']}'.isEmpty ? s.t('student') : '${r['who']}'),
            subtitle: Text([
              _planName(r),
              _statusLabel(s, '${r['status']}'),
              _endsLabel(r),
            ].where((x) => x.isNotEmpty).join(' · ')),
            trailing: r['status'] == 'active'
                ? TextButton(
                    onPressed: () => _cancel(r),
                    child: Text(s.t('cancel')))
                : null,
          ),
        ),
    ]);
  }
}
