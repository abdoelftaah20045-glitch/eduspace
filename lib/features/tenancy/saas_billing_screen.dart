import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import 'data/tenancy_repo.dart';

/// Super admin: platform plans and SaaS invoices for organizations.
/// Needs the part75 tables; until then it says "not set up yet".
class SaasBillingScreen extends StatefulWidget {
  const SaasBillingScreen({super.key});

  @override
  State<SaasBillingScreen> createState() => _SaasBillingScreenState();
}

class _SaasBillingScreenState extends State<SaasBillingScreen> {
  static SupabaseClient get _c => Supabase.instance.client;
  List<Map<String, dynamic>>? _plans;
  List<Map<String, dynamic>>? _invoices;
  List<Map<String, dynamic>> _tenants = const [];
  bool _missing = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await _c.from('platform_plans').select().order('price');
      final i = await _c
          .from('saas_invoices')
          .select('*, tenants(name), platform_plans(name)')
          .order('created_at', ascending: false)
          .limit(200);
      final t = await _c.from('tenants').select('id,name').order('name');
      if (!mounted) return;
      setState(() {
        _plans = List<Map<String, dynamic>>.from(p as List);
        _invoices = List<Map<String, dynamic>>.from(i as List);
        _tenants = List<Map<String, dynamic>>.from(t as List);
        _missing = false;
        _failed = false;
      });
    } catch (e) {
      if (!mounted) return;
      final missing = TenancyRepository.isMissingSchema(e);
      setState(() {
        _plans ??= const [];
        _invoices ??= const [];
        _missing = missing;
        _failed = !missing;
      });
    }
  }

  void _err() {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(S.of(context).t('generic_error'))));
  }

  Future<void> _addPlan() async {
    final s = S.of(context);
    final name = TextEditingController();
    final price = TextEditingController();
    final students = TextEditingController();
    final staff = TextEditingController();
    final storage = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('saas_new_plan')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                decoration: InputDecoration(labelText: s.t('saas_plan_name'))),
            TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: s.t('price'))),
            TextField(
                controller: students,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                    labelText: s.t('saas_max_students'),
                    helperText: s.t('saas_limit_hint'))),
            TextField(
                controller: staff,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: s.t('saas_max_staff'))),
            TextField(
                controller: storage,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: s.t('saas_max_storage'))),
          ]),
        ),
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
      await _c.from('platform_plans').insert({
        'name': name.text.trim(),
        'price': double.tryParse(price.text.trim()) ?? 0,
        'max_students': int.tryParse(students.text.trim()),
        'max_staff': int.tryParse(staff.text.trim()),
        'max_storage_gb': int.tryParse(storage.text.trim()),
      });
      await _load();
    } catch (_) {
      if (mounted) _err();
    }
  }

  Future<void> _addInvoice() async {
    final s = S.of(context);
    if (_tenants.isEmpty) return;
    String tenant = '${_tenants.first['id']}';
    String? plan;
    final amount = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(s.t('saas_new_invoice')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              initialValue: tenant,
              items: [
                for (final t in _tenants)
                  DropdownMenuItem(
                      value: '${t['id']}', child: Text('${t['name']}')),
              ],
              onChanged: (v) => set(() => tenant = v ?? tenant),
            ),
            DropdownButtonFormField<String?>(
              initialValue: plan,
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('-')),
                for (final p in _plans ?? const [])
                  DropdownMenuItem<String?>(
                      value: '${p['id']}', child: Text('${p['name']}')),
              ],
              onChanged: (v) => set(() => plan = v),
            ),
            TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: s.t('saas_amount'))),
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
      ),
    );
    final a = double.tryParse(amount.text.trim());
    if (ok != true || a == null || a < 0) return;
    try {
      await _c.from('saas_invoices').insert(
          {'tenant_id': tenant, 'plan_id': plan, 'amount': a});
      await _load();
    } catch (_) {
      if (mounted) _err();
    }
  }

  Future<void> _setStatus(String id, String status) async {
    try {
      // Read the row back: an update that matches nothing returns success, and
      // the reload would then show the old status as if the change had stuck.
      final done = await _c.from('saas_invoices').update({
        'status': status,
        'paid_at': status == 'paid' ? DateTime.now().toUtc().toIso8601String() : null,
      }).eq('id', id).select('id');
      if ((done as List).isEmpty) throw Exception('invoice not updated');
      await _load();
    } catch (_) {
      if (mounted) _err();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s.t('saas_billing')),
          bottom: TabBar(tabs: [
            Tab(text: s.t('saas_plans')),
            Tab(text: s.t('saas_invoices')),
          ]),
        ),
        body: _plans == null
            ? const Center(child: CircularProgressIndicator())
            : _failed
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(s.t('generic_error'),
                              textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ],
                      ),
                    ),
                  )
            : _missing
                ? Center(
                    child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(s.t('saas_not_set_up'),
                            textAlign: TextAlign.center)))
                : TabBarView(children: [
                    _list(
                      onAdd: _addPlan,
                      children: [
                        for (final p in _plans!)
                          ListTile(
                            title: Text('${p['name']}'),
                            subtitle: Text(_planLine(s, p)),
                          ),
                      ],
                    ),
                    _list(
                      onAdd: _addInvoice,
                      children: [
                        for (final i in _invoices!)
                          ListTile(
                            title: Text(
                                '${(i['tenants'] as Map?)?['name'] ?? ''} · ${i['amount']} ${i['currency']}'),
                            subtitle: Text(
                                '${i['status']}${(i['platform_plans'] as Map?) == null ? '' : ' · ${(i['platform_plans'] as Map)['name']}'}'),
                            trailing: i['status'] == 'unpaid'
                                ? PopupMenuButton<String>(
                                    onSelected: (v) =>
                                        _setStatus('${i['id']}', v),
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                          value: 'paid',
                                          child: Text(s.t('saas_mark_paid'))),
                                      PopupMenuItem(
                                          value: 'void',
                                          child: Text(s.t('saas_void'))),
                                    ],
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ]),
      ),
    );
  }

  String _planLine(S s, Map<String, dynamic> p) {
    final parts = <String>[
      '${p['price']} ${p['currency']} / ${p['billing_interval']}',
    ];
    if (p['max_students'] != null) {
      parts.add('${s.t('dz_students')} ${p['max_students']}');
    }
    if (p['max_staff'] != null) {
      parts.add('${s.t('dz_staff')} ${p['max_staff']}');
    }
    if (p['max_storage_gb'] != null) {
      parts.add('${s.t('dz_storage')} ${p['max_storage_gb']} GB');
    }
    return parts.join(' · ');
  }

  Widget _list({required VoidCallback onAdd, required List<Widget> children}) {    return Scaffold(
      floatingActionButton:
          FloatingActionButton(onPressed: onAdd, child: const Icon(Icons.add)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: children.isEmpty
            ? ListView(children: [
                const SizedBox(height: 120),
                Center(child: Text(S.of(context).t('saas_empty'))),
              ])
            : ListView(children: children),
      ),
    );
  }
}
