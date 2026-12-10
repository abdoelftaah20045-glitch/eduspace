import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'data/tenancy_repo.dart';
import 'all_users_screen.dart';
import 'saas_billing_screen.dart';
import 'tenant_danger_zone_screen.dart';
import 'tenant_members_screen.dart';

/// Platform super admin: create and manage every tenant (organization)
/// on the platform. Gated by TenancyRepository.isSuperAdmin() at the
/// entry point and by RLS on the server.
class SuperAdminScreen extends StatefulWidget {
  const SuperAdminScreen({super.key});

  @override
  State<SuperAdminScreen> createState() => _SuperAdminScreenState();
}

class _SuperAdminScreenState extends State<SuperAdminScreen> {
  List<Map<String, dynamic>>? _tenants;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await TenancyRepository.fetchAllTenants();
      if (mounted) setState(() => _tenants = rows);
    } catch (_) {
      if (mounted) {
        setState(() => _tenants = const []);
        // Say it failed instead of leaving an empty list that looks like no data.
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(S.of(context).t('generic_error'))));
      }
    }
  }

  Future<void> _edit([Map<String, dynamic>? tenant]) async {
    final s = S.of(context);
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _TenantDialog(tenant: tenant),
    );
    if (result == true) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(s.t(tenant == null ? 'tenant_created' : 'saved_ok'))));
      }
    }
  }

  Future<void> _toggleStatus(Map<String, dynamic> tenant) async {
    final s = S.of(context);
    final suspended = tenant['status'] == 'suspended';
    try {
      await TenancyRepository.updateTenant(tenant['id'] as String,
          {'status': suspended ? 'active' : 'suspended'});
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    }
  }

  String _planLine(S s, Map<String, dynamic> t) {
    final plan = t['platform_plans'];
    if (plan is! Map) return '${s.t('plan_label')}: ${s.t('no_plan')}';
    final parts = <String>[];
    if (plan['max_students'] != null) {
      parts.add('${s.t('dz_students')} ${plan['max_students']}');
    }
    if (plan['max_staff'] != null) {
      parts.add('${s.t('dz_staff')} ${plan['max_staff']}');
    }
    if (plan['max_storage_gb'] != null) {
      parts.add('${plan['max_storage_gb']} GB');
    }
    return '${s.t('plan_label')}: ${plan['name']}'
        '${parts.isEmpty ? '' : ' · ${parts.join(' · ')}'}';
  }

  Future<void> _assignPlan(Map<String, dynamic> tenant) async {
    final s = S.of(context);
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _PlanDialog(tenant: tenant),
    );
    if (changed == true) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('saved_ok'))));
      }
    }
  }

  Future<void> _openDanger(Map<String, dynamic> tenant) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TenantDangerZoneScreen(
        tenantId: tenant['id'] as String,
        tenantName: tenant['name'] as String? ?? '',
        tenantSlug: tenant['slug'] as String? ?? '',
      ),
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tenants = _tenants;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('super_admin_panel')),
        actions: [
          IconButton(
            tooltip: s.t('all_users_label'),
            icon: const Icon(Icons.people),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AllUsersScreen())),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const SaasBillingScreen())),
            child: Text(s.t('saas_billing')),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: Text(s.t('new_tenant')),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: tenants == null
            ? const Center(child: CircularProgressIndicator())
            : ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                itemCount: tenants.length,
                itemBuilder: (context, i) {
                  final t = tenants[i];
                  final suspended = t['status'] == 'suspended';
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text(
                          (t['name'] as String? ?? '?')
                              .substring(0, 1)
                              .toUpperCase(),
                        ),
                      ),
                      title: Text(t['name'] as String? ?? ''),
                      subtitle: Text(
                        '${t['slug']} · ${s.t('invite_code_label')}: ${t['invite_code'] ?? '-'}'
                        '${suspended ? ' · ${s.t('tenant_suspended')}' : ''}\n'
                        '${_planLine(s, t)}',
                      ),
                      isThreeLine: true,
                      trailing: PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'edit') _edit(t);
                          if (v == 'toggle') _toggleStatus(t);
                          if (v == 'members') {
                            Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => TenantMembersScreen(
                                tenantId: t['id'] as String,
                                tenantName: t['name'] as String?,
                              ),
                            ));
                          }
                          if (v == 'plan') _assignPlan(t);
                          if (v == 'danger') _openDanger(t);
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'edit', child: Text(s.t('edit'))),
                          PopupMenuItem(
                            value: 'toggle',
                            child: Text(s.t(suspended
                                ? 'activate_tenant'
                                : 'suspend_tenant')),
                          ),
                          PopupMenuItem(
                            value: 'members',
                            child: Text(s.t('tenant_members')),
                          ),
                          PopupMenuItem(
                            value: 'plan',
                            child: Text(s.t('plan_assign')),
                          ),
                          PopupMenuItem(
                            value: 'danger',
                            child: Text(s.t('dz_title')),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _TenantDialog extends StatefulWidget {
  const _TenantDialog({this.tenant});

  final Map<String, dynamic>? tenant;

  @override
  State<_TenantDialog> createState() => _TenantDialogState();
}

class _TenantDialogState extends State<_TenantDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.tenant?['name'] as String? ?? '');
  late final _slug = TextEditingController(text: widget.tenant?['slug'] as String? ?? '');
  late final _invite = TextEditingController(text: widget.tenant?['invite_code'] as String? ?? '');
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _slug.dispose();
    _invite.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = S.of(context);
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      if (widget.tenant == null) {
        await TenancyRepository.createTenant(
          name: _name.text,
          slug: _slug.text,
          inviteCode: _invite.text,
        );
      } else {
        await TenancyRepository.updateTenant(
          widget.tenant!['id'] as String,
          {
            'name': _name.text.trim(),
            'invite_code': _invite.text.trim().isEmpty
                ? TenancyRepository.generateInviteCode()
                : _invite.text.trim().toUpperCase(),
          },
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isNew = widget.tenant == null;
    return AlertDialog(
      title: Text(s.t(isNew ? 'new_tenant' : 'edit_tenant')),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: s.t('tenant_name')),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? s.t('required_field') : null,
            ),
            if (isNew) ...[
              const SizedBox(height: 12),
              TextFormField(
                controller: _slug,
                decoration: InputDecoration(labelText: s.t('tenant_slug')),
                validator: (v) {
                  final value = v?.trim() ?? '';
                  if (value.isEmpty) return s.t('required_field');
                  if (!RegExp(r'^[a-z0-9-]+$').hasMatch(value)) {
                    return s.t('slug_invalid');
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _invite,
              decoration: InputDecoration(
                labelText: s.t('invite_code_label'),
                helperText: s.t('invite_code_hint'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(s.t('cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(s.t('save')),
        ),
      ],
    );
  }
}

/// Assign one plan to one organization, and show what it is using today.
class _PlanDialog extends StatefulWidget {
  const _PlanDialog({required this.tenant});

  final Map<String, dynamic> tenant;

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  List<Map<String, dynamic>> _plans = const [];
  Map<String, dynamic>? _usage;
  String? _selected;
  bool _loaded = false;
  bool _loadFailed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.tenant['id'] as String;
    try {
      final plans = await TenancyRepository.fetchPlans();
      final usage = await TenancyRepository.fetchUsage(id);
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _usage = usage;
        _selected = widget.tenant['plan_id'] as String?;
      });
    } catch (_) {
      // Say the plans could not be read rather than spinning for ever.
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await TenancyRepository.assignPlan(
          widget.tenant['id'] as String, _selected);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).t('generic_error'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final usage = _usage;
    return AlertDialog(
      title: Text('${s.t('plan_assign')} · ${widget.tenant['name']}'),
      content: !_loaded
          ? const SizedBox(
              height: 80, child: Center(child: CircularProgressIndicator()))
          : _loadFailed
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(s.t('generic_error')))
              : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (usage != null) ...[
                  Text('${s.t('dz_students')}: ${usage['students']}'),
                  Text('${s.t('dz_staff')}: ${usage['staff']}'),
                  Text('${s.t('dz_storage')}: ${_gb(usage['storage_bytes'])} GB'),
                  const SizedBox(height: 12),
                ],
                if (_plans.isEmpty)
                  Text(s.t('plan_none_yet'))
                else
                  DropdownButtonFormField<String?>(
                    initialValue: _selected,
                    items: [
                      DropdownMenuItem<String?>(
                          value: null, child: Text(s.t('no_plan'))),
                      for (final p in _plans)
                        DropdownMenuItem<String?>(
                            value: '${p['id']}',
                            child: Text('${p['name']} · ${p['price']} '
                                '${p['currency']}')),
                    ],
                    onChanged: (v) => setState(() => _selected = v),
                  ),
                if (_selected != null) ...[
                  const SizedBox(height: 12),
                  Text(_limitsLine(s), style: Theme.of(context).textTheme.bodySmall),
                ],
              ],
            ),
      actions: [
        TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: Text(s.t('cancel'))),
        FilledButton(
            onPressed: _saving || !_loaded || _loadFailed ? null : _save,
            child: Text(s.t('save'))),
      ],
    );
  }

  String _limitsLine(S s) {
    final plan = _plans.where((p) => '${p['id']}' == _selected).toList();
    if (plan.isEmpty) return '';
    final p = plan.first;
    final parts = <String>[];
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

  String _gb(Object? bytes) {
    final n = bytes is num ? bytes.toDouble() : 0;
    final gb = n / (1024 * 1024 * 1024);
    return gb.toStringAsFixed(gb >= 10 ? 0 : 1);
  }
}
