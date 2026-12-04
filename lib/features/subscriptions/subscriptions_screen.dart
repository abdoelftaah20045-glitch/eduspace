import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/disk_cache.dart';
import '../../core/l10n.dart';
import '../../core/tenant.dart';

/// Student: my subscription state and the plans the organization offers.
/// Payment stays manual, so this screen only reports and points to support.
class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({super.key});

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  List<Map<String, dynamic>>? _mine;
  List<Map<String, dynamic>> _plans = [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  /// Shows the last saved subscriptions and plans straight away, before the
  /// network answers.
  Future<void> _warm() async {
    if (_mine != null) return;
    final mine = await DiskCache.load('my_subs');
    final plans = await DiskCache.load('sub_plans');
    if (!mounted || _mine != null) return;
    if (mine.isEmpty && plans.isEmpty) return;
    setState(() {
      _mine = mine;
      if (plans.isNotEmpty) _plans = plans;
    });
  }

  Future<void> _load() async {
    final c = Supabase.instance.client;
    final uid = c.auth.currentUser?.id;
    if (uid == null) return;
    try {
      // My subscriptions and the available plans are independent reads.
      final fMine = c
          .from('subscriptions')
          .select('id, status, starts_at, ends_at, subscription_plans(name)')
          .eq('user_id', uid)
          .order('ends_at', ascending: false)
          .limit(20);
      final fPlans = c
          .from('subscription_plans')
          .select('id, name, months, price, currency')
          .eq('tenant_id', TenantContext.id)
          .eq('active', true)
          .order('price');
      final mine = await fMine;
      final plans = await fPlans;
      if (!mounted) return;
      final mineRows = [for (final r in mine) Map<String, dynamic>.from(r)];
      final planRows = [for (final r in plans) Map<String, dynamic>.from(r)];
      DiskCache.save('my_subs', mineRows);
      DiskCache.save('sub_plans', planRows);
      setState(() {
        _mine = mineRows;
        _plans = planRows;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        // A saved copy beats an error screen.
        final hadCache = _mine != null;
        _mine ??= const [];
        _failed = !hadCache;
      });
    }
  }

  String _planName(Map<String, dynamic> r) {
    final p = r['subscription_plans'];
    return p is Map ? '${p['name'] ?? ''}' : '';
  }

  String _statusLabel(S s, String st) {
    if (st == 'active') return s.t('status_active');
    if (st == 'cancelled' || st == 'canceled') return s.t('status_cancelled');
    if (st == 'expired') return s.t('sub_status_expired');
    return st;
  }

  DateTime? _parse(dynamic v) => DateTime.tryParse('$v');

  String _date(dynamic v) {
    final t = _parse(v);
    if (t == null) return '';
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }

  int _daysLeft(dynamic v) {
    final t = _parse(v);
    if (t == null) return 0;
    final d = t.difference(DateTime.now()).inDays;
    return d < 0 ? 0 : d;
  }

  String _planLine(Map<String, dynamic> p) {
    final s = S.of(context);
    final cur = '${p['currency'] ?? ''}'.trim();
    return '${p['months']} ${s.t('admin_plan_months')} · '
        '${p['price']}${cur.isEmpty ? '' : ' $cur'}';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final mine = _mine;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('subs_my_title'))),
      body: mine == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_failed)
                    Row(children: [
                      Expanded(child: Text(s.t('generic_error'))),
                      TextButton(
                          onPressed: _load, child: Text(s.t('retry'))),
                    ]),
                  if (!_failed && mine.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(children: [
                          const Icon(Icons.workspace_premium_outlined,
                              size: 40, color: Colors.grey),
                          const SizedBox(height: 8),
                          Text(s.t('subs_none_hint'),
                              textAlign: TextAlign.center),
                        ]),
                      ),
                    ),
                  for (final r in mine) _subCard(s, r),
                  const SizedBox(height: 16),
                  Text(s.t('subs_plans_available'),
                      style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (_plans.isEmpty)
                    Text(s.t('plans_none'),
                        style: const TextStyle(color: Colors.grey))
                  else
                    for (final p in _plans)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.payments_outlined),
                          title: Text('${p['name']}'),
                          subtitle: Text(_planLine(p)),
                        ),
                      ),
                ],
              ),
            ),
    );
  }

  Widget _subCard(S s, Map<String, dynamic> r) {
    final status = '${r['status']}';
    final days = _daysLeft(r['ends_at']);
    final active = status == 'active' && days > 0;
    final name = _planName(r);
    final parts = <String>[
      _statusLabel(s, status),
      if (active) '${s.t('subs_remaining')} $days ${s.t('day')}',
      '${s.t('subs_ends_on')} ${_date(r['ends_at'])}',
    ];
    return Card(
      child: ListTile(
        leading: Icon(
          active ? Icons.verified_outlined : Icons.workspace_premium_outlined,
          color: active ? Colors.green : Colors.grey,
        ),
        title: Text(name.isEmpty ? s.t('subs_my_title') : name),
        subtitle: Text(parts.join(' · ')),
      ),
    );
  }
}
