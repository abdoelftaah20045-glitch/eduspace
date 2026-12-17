import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/tenant.dart';
import 'data/admin_cache.dart';

/// Admin: deadline length for lesson assignments, and review of the
/// assignment cards (drafts from the video pass or made by hand).
class AdminLessonAssignmentsScreen extends StatefulWidget {
  const AdminLessonAssignmentsScreen({super.key});

  @override
  State<AdminLessonAssignmentsScreen> createState() => _AdminLessonAssignmentsScreenState();
}

class _AdminLessonAssignmentsScreenState extends State<AdminLessonAssignmentsScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  final _hours = TextEditingController(text: '24');
  List<Map<String, dynamic>>? _rows;
  String? _err;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  /// Shows the last saved lesson assignments straight away, before the
  /// network answers.
  Future<void> _warm() async {
    if (_rows != null) return;
    final saved = await AdminCache.load('lesson_assignments');
    if (!mounted || _rows != null) return;
    if (saved.isNotEmpty) setState(() => _rows = saved);
  }

  @override
  void dispose() {
    _hours.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final st = await _c
          .from('tenant_settings')
          .select('setting_value')
          .eq('tenant_id', TenantContext.id)
          .eq('setting_key', 'assignment_defaults')
          .maybeSingle();
      final v = st?['setting_value'];
      if (v is Map && v['hours'] != null) _hours.text = '${v['hours']}';
      final rows = await _c
          .from('assignments')
          .select('id,title,status,questions,allow_late,lesson_id,course_id,ai_generated,created_at')
          .not('lesson_id', 'is', null)
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(500);
      final list = List<Map<String, dynamic>>.from(rows);
      AdminCache.save('lesson_assignments', list);
      if (mounted) {
        setState(() {
          _rows = list;
          _err = null;
        });
      }
    } catch (_) {
      if (mounted) {
        final hadCache = _rows != null;
        setState(() {
          _rows ??= const [];
          if (!hadCache) _err = S.of(context).t('la_need_p39');
        });
      }
    }
  }

  Future<void> _saveHours() async {
    final h = int.tryParse(_hours.text.trim());
    if (h == null || h < 1 || h > 720) {
      _snack(S.of(context).t('la_hours_range'));
      return;
    }
    try {
      await _c.from('tenant_settings').upsert({
        'tenant_id': TenantContext.id,
        'setting_key': 'assignment_defaults',
        'setting_value': {'hours': h},
      }, onConflict: 'tenant_id,setting_key');
      if (!mounted) return;
      _snack(S.of(context).t('la_saved'));
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('la_error'));
    }
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _set(Map<String, dynamic> r, Map<String, dynamic> patch) async {
    try {
      // Publish, draft and allow-late all answer success when the rules filter
      // the row out, and the list would then reload showing the old value with
      // no reason given.
      final done = await _c
          .from('assignments')
          .update(patch)
          .eq('id', r['id'])
          .select('id');
      if ((done as List).isEmpty) throw Exception('assignment not updated');
      await _load();
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('la_error'));
    }
  }

  Future<void> _publishAll() async {
    // The drafts the list is showing right now, so a write that reaches no
    // row (a policy or a stale tenant id) is not reported as a success.
    final drafts = (_rows ?? const <Map<String, dynamic>>[])
        .where((r) => r['status'] == 'draft')
        .length;
    try {
      final done = await _c
          .from('assignments')
          .update({'status': 'published'})
          .not('lesson_id', 'is', null)
          .eq('status', 'draft')
          .eq('tenant_id', TenantContext.id)
          .select('id');
      if (drafts > 0 && (done as List).isEmpty) {
        throw Exception('no assignment published');
      }
      await _load();
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('la_error'));
    }
  }

  Future<void> _edit(Map<String, dynamic> r) async {
    final c = TextEditingController(text: [for (final q in (r['questions'] as List? ?? const [])) '$q'].join('\n'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).t('la_questions')),
        content: TextField(controller: c, minLines: 4, maxLines: 10),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.of(context).t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.of(context).t('la_save'))),
        ],
      ),
    );
    if (ok == true) {
      final qs = c.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
      if (qs.isNotEmpty) await _set(r, {'questions': qs, 'max_points': qs.length * 2});
    }
    c.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final drafts = rows?.where((r) => r['status'] == 'draft').length ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).t('la_title'))),
      body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(S.of(context).t('la_default_hours'),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Row(children: [
                SizedBox(
                    width: 100,
                    child: TextField(
                        controller: _hours,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true))),
                const SizedBox(width: 12),
                FilledButton(onPressed: _saveHours, child: Text(S.of(context).t('la_save'))),
              ]),
              const SizedBox(height: 8),
              Text(S.of(context).t('la_override'),
                  style: const TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        if (_err != null) Padding(padding: const EdgeInsets.all(8), child: Text(_err!)),
        if (rows == null && _err == null) const Center(child: CircularProgressIndicator()),
        if (rows != null) ...[
          if (drafts > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: OutlinedButton(onPressed: _publishAll, child: Text(S.of(context).t('la_publish_drafts').replaceAll('{n}', '$drafts'))),
            ),
          if (rows.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(S.of(context).t('la_none'))),
          for (final r in rows)
            Card(
              child: ExpansionTile(
                title: Text('${r['title']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '${r['status'] == 'draft' ? S.of(context).t('la_draft') : S.of(context).t('la_published')}${r['ai_generated'] == true ? S.of(context).t('la_ai') : ''}${r['allow_late'] == true ? S.of(context).t('la_late_ok') : ''}'),
                children: [
                  for (final q in (r['questions'] as List? ?? const [])) ListTile(dense: true, title: Text('$q')),
                  Wrap(spacing: 8, children: [
                    TextButton(
                        onPressed: () => _set(r, {'status': r['status'] == 'draft' ? 'published' : 'draft'}),
                        child: Text(r['status'] == 'draft' ? S.of(context).t('la_publish') : S.of(context).t('la_to_draft'))),
                    TextButton(onPressed: () => _edit(r), child: Text(S.of(context).t('la_edit_q'))),
                    TextButton(
                        onPressed: () => _set(r, {'allow_late': r['allow_late'] != true}),
                        child: Text(r['allow_late'] == true ? S.of(context).t('la_block_late') : S.of(context).t('la_allow_late'))),
                    TextButton(
                        onPressed: () async {
                          final msg = S.of(context).t('la_error');
                          var gone = false;
                          try {
                            final done = await _c
                                .from('assignments')
                                .delete()
                                .eq('id', r['id'])
                                .select('id');
                            gone = (done as List).isNotEmpty;
                          } catch (_) {
                            gone = false;
                          }
                          if (!mounted) return;
                          if (!gone) {
                            _snack(msg);
                            return;
                          }
                          await _load();
                        },
                        child: Text(S.of(context).t('delete'))),
                  ]),
                ],
              ),
            ),
        ],
      ])),
    );
  }
}
