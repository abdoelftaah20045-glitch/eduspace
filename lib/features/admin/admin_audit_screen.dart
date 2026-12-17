import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/course_source.dart';
import '../../core/search_norm.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auto_category.dart';
import 'data/admin_tools_repo.dart';

/// Admin: full audit (فحص شامل) of courses, books, assignments and exams.
/// The server (daily + "run now") writes the findings; this screen lists them,
/// and "اصلاح المشاكل" fixes what can be fixed automatically. Anything
/// destructive is listed in a confirm dialog first; nothing is hard-deleted.
class AdminAuditScreen extends StatelessWidget {
  const AdminAuditScreen({super.key});

  static const _tabs = [
    ('course', 'au_courses'),
    ('book', 'au_books'),
    ('assignment', 'au_assignments'),
    ('exam', 'au_exams'),
  ];

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: _tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(S.of(context).t('au_title')),
          bottom: TabBar(isScrollable: true, tabs: [for (final t in _tabs) Tab(text: S.of(context).t(t.$2))]),
        ),
        body: TabBarView(children: [for (final t in _tabs) _AuditTab(kind: t.$1)]),
      ),
    );
  }
}

class _Fix {
  _Fix(this.desc, this.codes, this.run, {this.destructive = false});
  final String desc;
  final List<int> codes; // finding ids this fix resolves
  final Future<void> Function() run;
  final bool destructive;
}

class _AuditTab extends StatefulWidget {
  const _AuditTab({required this.kind});
  final String kind;

  @override
  State<_AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<_AuditTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  SupabaseClient get _c => Supabase.instance.client;

  /// One fix step. The runner counts a step as fixed when this returns, and then
  /// deletes its findings, so a write the row rules filtered out has to throw:
  /// otherwise the audit reports the problem as gone while nothing changed.
  Future<void> _write(
      String table, Map<String, dynamic> values, String id) async {
    final done = await _c.from(table).update(values).eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('$table not updated');
  }
  Map<String, dynamic>? _run;
  List<Map<String, dynamic>> _items = [];
  String _query = '';
  bool _loading = true;
  bool _busy = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _failed = false;

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // Newest run first: without the order the server may return the oldest
      // run, which made the screen claim the daily audit had not run in 25h.
      final r = await _c
          .from('audit_runs')
          .select()
          .eq('kind', widget.kind)
          .order('started_at', ascending: false)
          .limit(1);
      final l = List<Map<String, dynamic>>.from(r as List);
      final f = <Map<String, dynamic>>[];
      for (var from = 0; from < 20000; from += 1000) {
        final rows = await _c
            .from('audit_findings')
            .select()
            .eq('kind', widget.kind)
            .order('id')
            .range(from, from + 999);
        f.addAll(List<Map<String, dynamic>>.from(rows as List));
        if (rows.length < 1000) break;
      }
      _run = l.isEmpty ? null : l.first;
      // group by item
      final by = <String, Map<String, dynamic>>{};
      for (final x in f) {
        final k = '${x['item_id']}';
        final g = by.putIfAbsent(k, () => {'id': k, 'label': x['item_label'], 'f': <Map<String, dynamic>>[]});
        (g['f'] as List<Map<String, dynamic>>).add(x);
      }
      _items = by.values.toList()
        ..sort((a, b) => (b['f'] as List).length.compareTo((a['f'] as List).length));
      _failed = false;
    } catch (e) {
      _failed = true;
      _msg = _t('au_load_fail', {'e': '$e'});
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _runNow() async {
    try {
      await _c.rpc('content_audit_run_now', params: {'p_kind': widget.kind});
      setState(() => _msg = _t('au_sent'));
    } catch (e) {
      setState(() => _msg = _t('au_run_fail', {'e': '$e'}));
    }
  }

  String _t(String k, [Map<String, String>? a]) {
    var v = S.of(context).t(k);
    a?.forEach((x, y) => v = v.replaceAll('{$x}', y));
    return v;
  }

  /// A run that started hours ago and never closed is not "still running".
  String _runState() {
    if (_run!['finished_at'] != null) return '';
    final st = DateTime.tryParse('${_run!['started_at']}');
    if (st != null && DateTime.now().difference(st).inHours >= 2) {
      return _t('au_stalled');
    }
    return _t('au_running');
  }

  String _ago(dynamic t) {
    final p = DateTime.tryParse('$t');
    if (p == null) return '$t'.replaceFirst('T', ' ').split('.').first;
    final l = p.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  // ---------------------------------------------------------------- fixes
  Future<List<_Fix>> _plan() async {
    final out = <_Fix>[];
    final all = [for (final g in _items) ...(g['f'] as List<Map<String, dynamic>>)];
    Iterable<Map<String, dynamic>> with_(String code) => all.where((x) => x['code'] == code);

    switch (widget.kind) {
      case 'course':
        for (final x in with_('no_cover')) {
          final cid = '${x['item_id']}';
          final ls = await _c.from('lessons').select('media_url').eq('course_id', cid).order('sort_order').limit(30);
          String? vid;
          for (final l in List<Map<String, dynamic>>.from(ls as List)) {
            vid = RegExp(r'(?:youtu\.be/|v=|/embed/)([A-Za-z0-9_-]{11})')
                .firstMatch('${l['media_url'] ?? ''}')
                ?.group(1);
            if (vid != null) break;
          }
          if (vid == null) continue;
          final v = vid;
          out.add(_Fix(_t('au_fx_cover', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            await _write('courses',
                {'cover_url': 'https://i.ytimg.com/vi/$v/hqdefault.jpg'}, cid);
          }));
        }
        for (final x in with_('no_category')) {
          final name = AutoCategory.suggest('${x['item_label']}');
          if (name.isEmpty) continue;
          final cid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_cat', {'t': '${x['item_label']}', 'c': name}), [(x['id'] as num).toInt()],
              () => AdminToolsRepository.setCourseField(cid, name)));
        }
        for (final x in with_('no_description')) {
          final cid = '${x['item_id']}';
          // The repaired description is read by students, so the unit word
          // follows the reader's language, not the admin's.
          final unit = _t('lessons');
          out.add(_Fix(_t('au_fx_desc', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            final c = await _c.from('courses').select('instructor_name').eq('id', cid).single();
            final n = await _c.from('lessons').select('id').eq('course_id', cid);
            final who = '${c['instructor_name'] ?? ''}'.trim();
            await _write('courses', {
              'description': '${who.isEmpty ? '' : '$who - '}${(n as List).length} $unit'
            }, cid);
          }));
        }
        for (final x in [...with_('no_lessons'), ...with_('all_hidden')]) {
          final cid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_unpub', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            await _write('courses', {'status': 'draft'}, cid);
          }, destructive: true));
        }
        // duplicates: archive all but the one with the most enrollments
        final dups = with_('duplicate').toList();
        if (dups.isNotEmpty) {
          final byTitle = <String, List<Map<String, dynamic>>>{};
          for (final x in dups) {
            (byTitle[('${x['item_label']}').trim().toLowerCase()] ??= []).add(x);
          }
          for (final g in byTitle.values) {
            if (g.length < 2) continue;
            final counts = <String, int>{};
            for (final x in g) {
              final e = await _c.from('enrollments').select('id').eq('course_id', '${x['item_id']}');
              counts['${x['item_id']}'] = (e as List).length;
            }
            g.sort((a, b) => (counts['${b['item_id']}'] ?? 0).compareTo(counts['${a['item_id']}'] ?? 0));
            for (final x in g.skip(1)) {
              final cid = '${x['item_id']}';
              out.add(_Fix(_t('au_fx_dup', {'t': '${x['item_label']}'}),
                  [(x['id'] as num).toInt()], () async {
                await _write('courses', {'status': 'archived'}, cid);
              }, destructive: true));
            }
          }
        }
        break;
      case 'book':
        for (final x in with_('cover_broken')) {
          final bid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_bad_cover', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            await _write('library_items', {'cover_url': null}, bid);
          }, destructive: true));
        }
        for (final x in with_('no_source')) {
          final t = '${x['item_label']}';
          final src = RegExp(r'^MIT\b').hasMatch(t)
              ? courseSourceLine(null, 'MIT OpenCourseWare',
                  label: _t('source_label'))
              : '';
          if (src.isEmpty) continue;
          final bid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_mit', {'t': t}), [(x['id'] as num).toInt()], () async {
            await _write('library_items', {'source': src}, bid);
          }));
        }
        break;
      case 'assignment':
        for (final x in with_('no_points')) {
          final aid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_points', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            await _write('assignments', {'max_points': 10}, aid);
          }));
        }
        for (final x in with_('attachment_broken')) {
          final aid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_bad_attach', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            await _write('assignments', {'attachment_url': null}, aid);
          }, destructive: true));
        }
        break;
      case 'exam':
        for (final x in with_('no_duration')) {
          final eid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_time', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            final q = await _c.from('exam_questions').select('question_id').eq('exam_id', eid);
            final n = (q as List).length;
            if (n == 0) throw Exception('exam has no questions to time');
            await _write('exams', {'duration_minutes': n}, eid);
          }));
        }
        for (final x in with_('no_questions')) {
          final eid = '${x['item_id']}';
          out.add(_Fix(_t('au_fx_noq', {'t': '${x['item_label']}'}), [(x['id'] as num).toInt()], () async {
            await _write('exams', {'status': 'draft'}, eid);
          }, destructive: true));
        }
        break;
    }
    return out;
  }

  Future<void> _fixAll() async {
    setState(() {
      _busy = true;
      _msg = _t('au_preparing');
    });
    List<_Fix> plan;
    try {
      plan = await _plan();
    } catch (e) {
      setState(() {
        _busy = false;
        _msg = _t('au_prep_fail', {'e': '$e'});
      });
      return;
    }
    if (!mounted) return;
    if (plan.isEmpty) {
      setState(() {
        _busy = false;
        _msg = _t('au_nothing');
      });
      return;
    }
    final destructive = plan.where((f) => f.destructive).toList();
    final safe = plan.where((f) => !f.destructive).toList();
    var applyDestructive = false;
    if (destructive.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(_t('au_confirm', {'n': '${destructive.length}'})),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(shrinkWrap: true, children: [
              for (final f in destructive.take(60)) Text('• ${f.desc}'),
              if (destructive.length > 60) Text(_t('au_and_more', {'n': '${destructive.length - 60}'})),
              const SizedBox(height: 8),
              Text(_t('au_safe_note', {'n': '${safe.length}'})),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('au_skip_these'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(_t('au_run_all'))),
          ],
        ),
      );
      applyDestructive = ok == true;
    }
    final todo = [...safe, if (applyDestructive) ...destructive];
    var done = 0, failed = 0;
    final fixedIds = <int>[];
    for (final f in todo) {
      try {
        await f.run();
        done++;
        fixedIds.addAll(f.codes);
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => _msg = _t('au_fixed_n', {'d': '$done', 'n': '${todo.length}'}));
    }
    try {
      if (fixedIds.isNotEmpty) await _c.from('audit_findings').delete().inFilter('id', fixedIds);
    } catch (_) {}
    try {
      await _c.rpc('content_audit_run_now', params: {'p_kind': widget.kind});
    } catch (_) {}
    await _load();
    if (mounted) {
      setState(() {
        _busy = false;
        _msg = _t('au_done_msg', {'d': '$done'}) +
            (failed > 0 ? _t('au_failed_part', {'f': '$failed'}) : '') +
            (applyDestructive || destructive.isEmpty
                ? ''
                : _t('au_skipped_part', {'n': '${destructive.length}'})) +
            _t('au_manual_part', {'n': '${_items.fold<int>(0, (a, g) => a + (g['f'] as List).length)}'});
      });
    }
  }

  // ------------------------------------------------------------------ ui
  /// Findings kept by the search box, grouped the same way. A group survives
  /// when any one of its findings matches, and only the matching ones show.
  List<Map<String, dynamic>> get _shown {
    if (_query.isEmpty) return _items;
    final out = <Map<String, dynamic>>[];
    for (final g in _items) {
      final hits = [
        for (final f in g['f'] as List<Map<String, dynamic>>)
          if (matchesAny(_query, {...f, 'label': g['label']})) f
      ];
      if (hits.isNotEmpty) out.add({...g, 'f': hits});
    }
    return out;
  }

  Color _sev(String s) => s == 'error' ? Colors.red : (s == 'warn' ? Colors.orange : Colors.blueGrey);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final problems = _items.fold<int>(0, (a, g) => a + (g['f'] as List).length);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(8), children: [
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : _fixAll,
              child: Text(_t('au_fix_btn')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(onPressed: _busy ? null : _runNow, child: Text(_t('au_run_now'))),
          ),
        ]),
        const SizedBox(height: 6),
        Text(_failed
            ? _t('au_state_fail')
            : _run == null
                ? _t('au_not_yet')
                : _t('au_last', {'a': _ago(_run!['started_at']), 's': _runState(), 'c': '${_run!['checked']}', 'p': '$problems'})),
        if (!_failed &&
            (_run == null ||
                DateTime.tryParse('${_run!['started_at']}') == null ||
                DateTime.now()
                        .difference(DateTime.parse('${_run!['started_at']}'))
                        .inHours >=
                    25))
          Text(_t('au_stale'),
              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
        if (_msg != null)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(_msg!)),
        if (_busy || _loading) const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator()),
        TextButton(onPressed: _load, child: Text(_t('au_refresh'))),
        TextField(
          decoration: InputDecoration(
              hintText: _t('search_hint'),
              prefixIcon: const Icon(Icons.search)),
          onChanged: (v) => setState(() => _query = v.trim()),
        ),
        if (_query.isNotEmpty && _shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_t('search_none')),
          ),
        for (final g in _shown)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 3),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${g['label']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                for (final f in g['f'] as List<Map<String, dynamic>>)
                  Row(children: [
                    Icon(Icons.circle, size: 8, color: _sev('${f['severity']}')),
                    const SizedBox(width: 6),
                    Expanded(child: Text('${f['reason']}')),
                  ]),
              ]),
            ),
          ),
      ]),
    );
  }
}
