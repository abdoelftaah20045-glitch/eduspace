import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/tenant.dart';
import 'data/admin_cache.dart';

/// Admin: generate a practice quiz for every lesson that has none, in one
/// run (free Gemini tier through the quiz-gen function). Drafts by default.
/// Questions come from the lesson title/description and the course topic, so
/// they are topic practice, not a check of what a given video said.
class AdminAiQuizScreen extends StatefulWidget {
  const AdminAiQuizScreen({super.key});

  @override
  State<AdminAiQuizScreen> createState() => _AdminAiQuizScreenState();
}

class _AdminAiQuizScreenState extends State<AdminAiQuizScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  List<Map<String, dynamic>>? _courses;
  final Set<String> _picked = {};
  bool _publish = false;
  bool _running = false;
  bool _stop = false;
  int _total = 0;
  int _done = 0;
  int _made = 0;
  int _skipped = 0;
  int _failed = 0;
  int _retry = 0;
  bool _diagBusy = false;
  String _diagText = '';
  int _quotaStreak = 0;
  String _current = '';
  String? _error;
  final List<String> _log = [];

  Map<String, dynamic>? _cfg;
  Map<String, dynamic>? _prog;
  String? _autoErr;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
    _loadAuto();
  }

  /// Shows the last saved course list straight away, before the network
  /// answers.
  Future<void> _warm() async {
    if (_courses != null) return;
    final saved = await AdminCache.load('ai_quiz_courses');
    if (!mounted || _courses != null) return;
    if (saved.isNotEmpty) setState(() => _courses = saved);
  }

  Future<void> _loadAuto() async {
    try {
      final row = await _c
          .from('quiz_auto_config')
          .select()
          .eq('tenant_id', TenantContext.id)
          .maybeSingle();
      final pr = await _c.rpc('quiz_auto_progress', params: {'t': TenantContext.id});
      if (!mounted) return;
      setState(() {
        _cfg = row == null ? <String, dynamic>{} : Map<String, dynamic>.from(row);
        _prog = pr is Map ? Map<String, dynamic>.from(pr) : null;
        _autoErr = null;
      });
    } catch (_) {
      if (mounted) setState(() => _autoErr = _t('aq_need_p37'));
    }
  }

  Future<void> _saveAuto(Map<String, dynamic> patch) async {
    try {
      final next = {...?_cfg, ...patch};
      await _c.from('quiz_auto_config').upsert({
        'tenant_id': TenantContext.id,
        'enabled': next['enabled'] == true,
        'publish': next['publish'] == true,
        'course_ids': next['course_ids'],
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        if (patch['enabled'] == true) 'paused_until': null,
        if (patch['enabled'] == true) 'last_error': null,
      });
      await _loadAuto();
    } catch (e) {
      if (mounted) setState(() => _autoErr = '$e');
    }
  }

  Widget _autoCard() {
    final cfg = _cfg;
    if (_autoErr != null) {
      return Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(_autoErr!)));
    }
    if (cfg == null) return const SizedBox.shrink();
    final p = _prog;
    final paused = DateTime.tryParse('${cfg['paused_until'] ?? ''}');
    final waiting = paused != null && paused.isAfter(DateTime.now().toUtc());
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(
            value: cfg['enabled'] == true,
            title: Text(_t('aq_auto_title')),
            subtitle: Text(
                _t('aq_auto_sub')),
            onChanged: (v) => _saveAuto({
              'enabled': v,
              'course_ids': _picked.isEmpty ? null : _picked.toList(),
            }),
          ),
          SwitchListTile(
            value: cfg['publish'] == true,
            title: Text(_t('aq_publish_direct_review')),
            onChanged: (v) => _saveAuto({'publish': v}),
          ),
          if (p != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                  _t('aq_progress', {'a': '${p['done']}', 'b': '${p['remaining']}', 'c': '${p['skipped']}'}),
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          if (waiting)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_t('aq_paused'))),
          if ('${cfg['last_error'] ?? ''}'.isNotEmpty)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('${cfg['last_error']}', style: const TextStyle(fontSize: 12))),
          TextButton(onPressed: _loadAuto, child: Text(_t('aq_refresh'))),
        ]),
      ),
    );
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('courses')
          .select('id,title,status')
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(1000);
      final list = List<Map<String, dynamic>>.from(rows);
      AdminCache.save('ai_quiz_courses', list);
      if (mounted) setState(() => _courses = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _stop = false;
      _done = _made = _skipped = _failed = _retry = _quotaStreak = 0;
      _log.clear();
      _error = null;
      _current = _t('aq_prep');
    });
    try {
      final ids = _picked.toList();
      final lessons = <Map<String, dynamic>>[];
      for (var i = 0; i < ids.length; i += 20) {
        final part = ids.sublist(i, i + 20 > ids.length ? ids.length : i + 20);
        final r = await _c
            .from('lessons')
            .select('id,title,course_id,sort_order')
            .inFilter('course_id', part)
            .order('sort_order')
            .limit(5000);
        lessons.addAll(List<Map<String, dynamic>>.from(r));
      }
      Set<String> have = {};
      try {
        final lids = [for (final l in lessons) '${l['id']}'];
        for (var i = 0; i < lids.length; i += 100) {
          final part = lids.sublist(i, i + 100 > lids.length ? lids.length : i + 100);
          final ex = await _c.from('exams').select('lesson_id').inFilter('lesson_id', part);
          have.addAll([for (final e in ex) '${e['lesson_id']}']);
        }
      } catch (_) {
        setState(() {
          _running = false;
          _error = _t('aq_need_p36');
        });
        return;
      }
      final todo = lessons.where((l) => !have.contains('${l['id']}')).toList();
      setState(() => _total = todo.length);
      for (final l in todo) {
        if (_stop || !mounted) break;
        setState(() => _current = '${l['title']}');
        try {
          final res = await _c.functions
              .invoke('quiz-gen', body: {'lesson_id': l['id'], 'publish': _publish, 'count': 10})
              .timeout(const Duration(seconds: 200));
          final d = res.data;
          if (d is Map && d['ok'] == true) {
            _made++;
            _quotaStreak = 0;
          } else if (d is Map && (d['quota'] == true || d['retry'] == true)) {
            // Free-tier limit or a temporary problem: retry later, not a failure.
            _retry++;
            _log.add(_t('aq_retry_log', {'t': '${l['title']}'}));
            if (d['quota'] == true) {
              _quotaStreak++;
              if (_quotaStreak >= 3) {
                setState(() => _error = _t('aq_quota'));
                break;
              }
              await Future<void>.delayed(const Duration(seconds: 65));
            }
          } else if (d is Map && d['skipped'] != null) {
            _skipped++;
            _log.add(_t('aq_skip_log', {'t': '${l['title']}', 'r': _skipReason('${d['skipped']}')}));
          } else if (d is Map && d['error'] == 'no_key') {
            setState(() => _error = _t('aq_no_key'));
            break;
          } else {
            _failed++;
            _log.add(_t('aq_fail_log', {'t': '${l['title']}', 'r': '${d is Map ? (d['detail'] ?? d['error']) : ''}'}));
          }
        } on FunctionException catch (e) {
          if (e.status == 404) {
            setState(() => _error = _t('aq_not_deployed'));
            break;
          }
          _failed++;
          _log.add(_t('aq_fail_log', {'t': '${l['title']}', 'r': '(${e.status})'}));
        } catch (e) {
          _failed++;
          _log.add(_t('aq_fail_log', {'t': '${l['title']}', 'r': ''}));
        }
        _done++;
        if (mounted) setState(() {});
        // Free tier allows only a few requests per minute.
        await Future<void>.delayed(const Duration(seconds: 12));
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
    if (mounted) setState(() => _running = false);
  }

  String _t(String k, [Map<String, String>? a]) {
    var v = S.of(context).t(k);
    a?.forEach((x, y) => v = v.replaceAll('{$x}', y));
    return v;
  }

  /// Why a lesson got no quiz, in plain words instead of the server's code.
  /// A code we do not know is shown as it is, so a new reason is never hidden.
  String _skipReason(String code) {
    switch (code) {
      case 'channel_not_connected':
        return _t('aq_r_channel_not_connected');
      case 'captions_not_configured':
        return _t('aq_r_captions_not_configured');
      case 'video_not_ours':
        return _t('aq_r_video_not_ours');
      case 'no_caption_track':
        return _t('aq_r_no_caption_track');
      case 'captions_unreadable':
        return _t('aq_r_captions_unreadable');
      case 'transcript_failed':
        return _t('aq_r_transcript_failed');
      case 'video_unavailable':
        return _t('aq_r_video_unavailable');
      default:
        return code;
    }
  }

  Future<void> _diag() async {
    setState(() {
      _diagBusy = true;
      _diagText = _t('aq_diag_busy');
    });
    String out;
    try {
      final res = await _c.functions
          .invoke('ai-assistant', body: {'diag': true}).timeout(const Duration(seconds: 90));
      final d = res.data;
      if (d is Map && d['probes'] is List) {
        final b = StringBuffer('${d['verdict']}\n');
        for (final p in (d['probes'] as List)) {
          if (p is Map) {
            b.writeln('${p['ok'] == true ? 'OK' : 'X'}  ${p['model']}  ${p['status']}${p['limit0'] == true ? '  (quota 0)' : ''}');
          }
        }
        out = b.toString();
      } else {
        out = _t('aq_unexpected', {'d': '$d'});
      }
    } catch (e) {
      out = _t('aq_diag_fail', {'e': '$e'});
    }
    if (mounted) {
      setState(() {
        _diagBusy = false;
        _diagText = out;
      });
    }
  }

  Widget _topAction() {
    final serverOk = _autoErr == null && _cfg != null;
    final on = serverOk && _cfg!['enabled'] == true;
    if (_running) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_t('aq_counts', {'d': '$_done', 't': '$_total', 'm': '$_made', 's': '$_skipped', 'r': '$_retry', 'f': '$_failed', 'c': _current}))),
        FilledButton(onPressed: () => setState(() => _stop = true), child: Text(_t('aq_stop'))),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: serverOk
              ? (on
                  ? () => _saveAuto({'enabled': false})
                  : (_picked.isEmpty
                      ? null
                      : () => _saveAuto({
                            'enabled': true,
                            'publish': _publish,
                            'course_ids': _picked.toList(),
                          })))
              : (_picked.isEmpty ? null : _run),
          child: Text(serverOk
              ? (on ? _t('aq_stop_server') : _t('aq_start_server', {'n': '${_picked.length}'}))
              : _t('aq_start', {'n': '${_picked.length}'})),
        ),
      ),
      if (serverOk)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_t('aq_server_note'),
              style: const TextStyle(fontSize: 12)),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final courses = _courses;
    return Scaffold(
      appBar: AppBar(title: Text(_t('aq_title'))),
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16), children: [
        _topAction(),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _diagBusy ? null : _diag,
          icon: const Icon(Icons.search),
          label: Text(_t('aq_check_key')),
        ),
        if (_diagText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: SelectableText(_diagText, style: const TextStyle(fontSize: 12)),
          ),
        _autoCard(),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
                _t('aq_about')),
          ),
        ),
        SwitchListTile(
          value: _publish,
          title: Text(_t('aq_publish_direct')),
          onChanged: _running ? null : (v) => setState(() => _publish = v),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (courses == null)
          const Center(child: CircularProgressIndicator())
        else ...[
          Wrap(children: [
            TextButton(
                onPressed: _running ? null : () => setState(() => _picked.addAll([for (final c in courses) '${c['id']}'])),
                child: Text(_t('aq_select_all'))),
            TextButton(
                onPressed: _running ? null : () => setState(_picked.clear),
                child: Text(_t('aq_clear'))),
          ]),
          for (final c in courses)
            CheckboxListTile(
              dense: true,
              value: _picked.contains('${c['id']}'),
              title: Text('${c['title']}', maxLines: 2, overflow: TextOverflow.ellipsis),
              onChanged: _running
                  ? null
                  : (v) => setState(() {
                        if (v == true) {
                          _picked.add('${c['id']}');
                        } else {
                          _picked.remove('${c['id']}');
                        }
                      }),
            ),
        ],
        if (!_running && (_made + _skipped + _failed + _retry) > 0)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_t('aq_done_line', {'m': '$_made', 's': '$_skipped', 'r': '$_retry', 'f': '$_failed'}),
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        for (final l in _log.take(60)) Text(l, style: const TextStyle(fontSize: 12)),
      ]),
    );
  }
}
