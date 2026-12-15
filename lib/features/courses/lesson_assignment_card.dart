import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/tenant.dart';
import '../tenancy/data/tenancy_repo.dart';

/// Short written assignment under a lesson. The clock starts when the student
/// taps "start"; the deadline length comes from the admin (lesson, course or
/// organization default, 24 h). Shows nothing when the lesson has none, or
/// when the SQL for it has not been run yet.
class LessonAssignmentCard extends StatefulWidget {
  const LessonAssignmentCard({super.key, required this.lessonId, this.locked = false, this.lockedText = ''});
  final String lessonId;
  final bool locked;
  final String lockedText;

  @override
  State<LessonAssignmentCard> createState() => _LessonAssignmentCardState();
}

class _LessonAssignmentCardState extends State<LessonAssignmentCard> {
  SupabaseClient get _c => Supabase.instance.client;
  Map<String, dynamic>? _a;
  Map<String, dynamic>? _sub;
  DateTime? _due;
  DateTime? _started;
  bool _allowLate = false;
  bool _busy = false;
  bool _failed = false;
  List<TextEditingController> _ctrls = [];
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _questions =>
      [for (final q in (_a?['questions'] as List? ?? const [])) '$q'];

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('assignments')
          .select()
          .eq('lesson_id', widget.lessonId)
          .eq('status', 'published')
          .limit(1);
      if (rows.isEmpty) return;
      final a = Map<String, dynamic>.from(rows.first);
      final uid = _c.auth.currentUser?.id;
      Map<String, dynamic>? sub;
      DateTime? started;
      if (uid != null) {
        final s = await _c
            .from('assignment_submissions')
            .select()
            .eq('assignment_id', a['id'])
            .eq('user_id', uid)
            .maybeSingle();
        if (s != null) sub = Map<String, dynamic>.from(s);
        final st = await _c
            .from('assignment_starts')
            .select('started_at')
            .eq('assignment_id', a['id'])
            .eq('user_id', uid)
            .maybeSingle();
        if (st != null) started = DateTime.tryParse('${st['started_at']}')?.toLocal();
      }
      if (!mounted) return;
      setState(() {
        _a = a;
        _sub = sub;
        _started = started;
        _allowLate = a['allow_late'] == true;
        _ctrls = [for (final _ in _questions) TextEditingController()];
      });
      if (started != null) await _window();
    } catch (e) {
      // A missing table means the feature is not set up yet, and the card stays
      // hidden as documented. Anything else (no network) must not hide an
      // assignment the student may owe: say it could not be loaded.
      if (!TenancyRepository.isMissingSchema(e) && mounted) {
        setState(() => _failed = true);
      }
    }
  }

  /// Starts the clock (first call) or reads it back.
  Future<void> _window() async {
    final r = await _c.rpc('assignment_window', params: {'p_assignment': _a!['id']});
    if (r is! Map || !mounted) return;
    if (r['locked'] == true) {
      _snack(S.of(context).t('asg_finish_video'));
      return;
    }
    setState(() {
      _started = DateTime.tryParse('${r['started_at']}')?.toLocal();
      _due = DateTime.tryParse('${r['due_at']}')?.toLocal();
      _allowLate = r['allow_late'] == true;
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      await _window();
    } catch (_) {
      // The screen can be gone by the time the answer arrives.
      if (mounted) _snack(S.of(context).t('generic_error'));
    }
    if (mounted) setState(() => _busy = false);
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _submit() async {
    final qs = _questions;
    if (_ctrls.any((c) => c.text.trim().isEmpty)) {
      _snack(S.of(context).t('asg_answer_all'));
      return;
    }
    setState(() => _busy = true);
    try {
      final text = [
        for (var i = 0; i < qs.length; i++) '${i + 1}) ${qs[i]}\n${_ctrls[i].text.trim()}'
      ].join('\n\n');
      final saved = await _c.from('assignment_submissions').upsert({
        'assignment_id': _a!['id'],
        'user_id': _c.auth.currentUser!.id,
        'tenant_id': TenantContext.id,
        'text_answer': text,
        'status': 'submitted',
        'submitted_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      }, onConflict: 'assignment_id,user_id').select('assignment_id');
      // A refused upsert that lands as an UPDATE comes back as zero rows with
      // no error, and the student would be told it was handed in when it was
      // not.
      if (saved.isEmpty) throw Exception('submission_not_saved');
      if (!mounted) return;
      _snack(S.of(context).t('asg_submitted_ok'));
      await _load();
    } catch (e) {
      if (!mounted) return;
      final sm = S.of(context);
      _snack('$e'.contains('assignment_closed')
          ? sm.t('asg_closed')
          : '$e'.contains('lesson_not_completed')
              ? sm.t('asg_finish_video')
              : sm.t('generic_error'));
    }
    if (mounted) setState(() => _busy = false);
  }

  String _left(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(h)}:${two(m)}:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final a = _a;
    if (a == null && _failed) {
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const Icon(Icons.wifi_off_rounded),
          title: Text(s.t('generic_error')),
          trailing: TextButton(
            onPressed: () {
              setState(() => _failed = false);
              _load();
            },
            child: Text(s.t('retry')),
          ),
        ),
      );
    }
    if (a == null) return const SizedBox.shrink();
    if (widget.locked) {
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const Icon(Icons.lock_outline),
          title: Text(S.of(context).t('asg_title'),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(widget.lockedText),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final graded = _sub?['status'] == 'graded';
    final submitted = _sub != null;
    final due = _due;
    final now = DateTime.now();
    final overdue = due != null && now.isAfter(due);
    final started = _started != null && due != null;
    final closed = overdue && !_allowLate && !submitted;

    Widget head(String badge, Color color) => Row(children: [
          Icon(Icons.edit_note, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
              child: Text(s.t('asg_title'),
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 16))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color.withValues(alpha: .15), borderRadius: BorderRadius.circular(20)),
            child: Text(badge, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ]);

    final children = <Widget>[];
    if (graded) {
      children.add(head(s.t('asg_graded'), const Color(0xFF2E9E5B)));
      children.add(const SizedBox(height: 8));
      children.add(Text(
          '${s.t('asg_score')}: ${_sub?['score']} / ${a['max_points']}',
          style: const TextStyle(fontWeight: FontWeight.w800)));
      if ('${_sub?['feedback'] ?? ''}'.isNotEmpty) {
        children.add(Text('${s.t('asg_teacher_note')}: ${_sub?['feedback']}'));
      }
    } else if (!started && !submitted) {
      children.add(head(s.t('asg_not_started'), Colors.grey));
      children.add(const SizedBox(height: 8));
      children.add(Text('${_questions.length} ${s.t('asg_intro')}'));
      children.add(const SizedBox(height: 8));
      children.add(FilledButton(
          onPressed: _busy ? null : _start,
          child: Text(s.t('asg_start'))));
    } else if (closed) {
      children.add(head(s.t('asg_missed'), const Color(0xFFE53935)));
      children.add(const SizedBox(height: 8));
      children.add(Text(s.t('asg_missed_body')));
    } else {
      final badge = submitted
          ? (_sub?['status'] == 'late'
              ? s.t('asg_late_submitted')
              : s.t('asg_submitted'))
          : (overdue ? s.t('asg_late') : s.t('asg_open'));
      children.add(head(badge, submitted ? const Color(0xFF2E9E5B) : (overdue ? const Color(0xFFF29900) : scheme.primary)));
      if (due != null) {
        children.add(const SizedBox(height: 8));
        children.add(Text(
            overdue
                ? s.t('asg_overdue_allowed')
                : '${s.t('asg_left')}: ${_left(due.difference(now))}',
            style: TextStyle(
                fontWeight: FontWeight.w800,
                color: overdue ? const Color(0xFFF29900) : scheme.primary)));
      }
      final qs = _questions;
      for (var i = 0; i < qs.length; i++) {
        children.add(const SizedBox(height: 12));
        children.add(Text('${i + 1}) ${qs[i]}', style: const TextStyle(fontWeight: FontWeight.w700)));
        children.add(const SizedBox(height: 4));
        children.add(TextField(
          controller: _ctrls[i],
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: s.t('asg_answer_hint')),
        ));
      }
      if (submitted && '${_sub?['text_answer'] ?? ''}'.isNotEmpty) {
        children.add(const SizedBox(height: 8));
        children.add(Text('${s.t('asg_last_submission')}:',
            style: const TextStyle(fontWeight: FontWeight.w700)));
        children.add(Text('${_sub?['text_answer']}', style: const TextStyle(fontSize: 12)));
      }
      children.add(const SizedBox(height: 12));
      children.add(FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(submitted ? s.t('asg_edit_submission') : s.t('asg_hand_in'))));
    }
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)),
    );
  }
}
