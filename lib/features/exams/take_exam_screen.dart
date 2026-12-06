import 'exam_result_screen.dart';
import 'dart:async';
import 'dart:convert';

import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../ai/ai_fab.dart';

import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import 'data/exam_models.dart';
import 'data/exams_repo.dart';

/// Timed exam runner: all questions on one scrollable page, submit once.
class TakeExamScreen extends StatefulWidget {
  const TakeExamScreen({super.key, required this.exam});

  final Exam exam;

  @override
  State<TakeExamScreen> createState() => _TakeExamScreenState();
}

class _TakeExamScreenState extends State<TakeExamScreen> {
  List<ExamQuestion>? _questions;
  String? _attemptId;
  String? _error;
  bool _submitting = false;
  Timer? _timer;
  Timer? _draftTimer;
  int _secondsLeft = 0;
  DateTime? _deadline;
  DateTime _startedAt = DateTime.now();
  /// Deadline saved with the draft: reopening the exam continues the same
  /// countdown instead of handing out a fresh one.
  DateTime? _restoredDeadline;
  DateTime? _restoredStart;

  /// questionId -> selected option ids (mcq/true_false/multi)
  final Map<String, Set<String>> _selected = {};

  /// questionId -> free text (fill_blank/essay)
  final Map<String, String> _texts = {};

  /// questionId -> card key, for the review sheet's jump-to-question.
  final Map<String, GlobalKey> _keys = {};

  bool _isAnswered(ExamQuestion q) {
    if (q.type == 'essay' || q.type == 'fill_blank') {
      return (_texts[q.id] ?? '').trim().isNotEmpty;
    }
    return (_selected[q.id] ?? const <String>{}).isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => aiFabHidden.value++);
    _start();
  }

  Future<void> _start() async {
    try {
      // Retrying must not open a second attempt for the same exam, and the
      // questions do not depend on the attempt: ask for both together.
      final fAttempt = _attemptId != null
          ? Future<String>.value(_attemptId!)
          : ExamsRepository.startAttempt(widget.exam.id);
      final fQuestions = ExamsRepository.fetchQuestions(widget.exam);
      final attemptId = await fAttempt;
      List<ExamQuestion> questions;
      try {
        questions = await fQuestions;
        _saveQuestions(widget.exam.id, questions);
      } catch (_) {
        // No connection: the questions kept from the last time this exam was
        // opened still let the student carry on and hand in.
        questions = await _savedQuestions(widget.exam.id);
        if (questions.isEmpty) rethrow;
      }
      // Answers given before the app closed or the connection dropped come
      // back instead of a blank sheet.
      await _restoreDraft(attemptId);
      if (!mounted) return;
      _startedAt = _restoredStart ?? DateTime.now();
      setState(() {
        _attemptId = attemptId;
        _questions = questions;
      });
      final fixed = widget.exam.durationMinutes;
      final perQ = RemoteUi.limit('exam_min_per_question', 1);
      final int? minutes = (fixed != null && fixed > 0)
          ? fixed
          : (perQ > 0 ? (questions.length * perQ).ceil() : null);
      if (minutes != null && minutes > 0) {
        // Count down from the wall clock instead of subtracting one per tick:
        // ticks stall while the app sits in the background, which used to hand
        // the student extra time.
        final saved = _restoredDeadline;
        _deadline = (saved != null && saved.isAfter(DateTime.now()))
            ? saved
            : DateTime.now().add(Duration(minutes: minutes));
        _secondsLeft = _deadline!.difference(DateTime.now()).inSeconds;
        if (_secondsLeft <= 0) {
          // The time ran out while the app was closed: hand in what was
          // saved instead of giving a fresh countdown.
          _secondsLeft = 0;
          _submit(fromTimer: true);
          return;
        }
        _timer = Timer.periodic(const Duration(seconds: 1), (t) {
          if (!mounted) {
            t.cancel();
            return;
          }
          final left = _deadline!.difference(DateTime.now()).inSeconds;
          setState(() => _secondsLeft = left < 0 ? 0 : left);
          if (left <= 0) {
            t.cancel();
            _submit(fromTimer: true);
          }
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'load');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => aiFabHidden.value--);
    _timer?.cancel();
    _draftTimer?.cancel();
    super.dispose();
  }

  static String _draftKey(String attemptId) => 'exam_draft_$attemptId';

  /// Saves the answers on the device shortly after each change, so a closed
  /// app or a dropped connection does not lose them.
  void _saveDraft() {
    final id = _attemptId;
    if (id == null) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString(
            _draftKey(id),
            jsonEncode({
              'selected': {
                for (final e in _selected.entries) e.key: e.value.toList()
              },
              'texts': _texts,
              'deadline': _deadline?.toIso8601String(),
              'started': _startedAt.toIso8601String(),
              'at': DateTime.now().toIso8601String(),
            }));
      } catch (_) {}
    });
  }

  /// The questions are kept on the device without any right/wrong flag, so
  /// an exam already opened can be resumed with no connection.
  String _qsKey(String examId) => 'exam_qs_$examId';

  Future<void> _saveQuestions(String examId, List<ExamQuestion> qs) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
          _qsKey(examId),
          jsonEncode([
            for (final q in qs)
              {
                'id': q.id,
                'type': q.type,
                'body': q.body,
                'points': q.points,
                'bank_id': q.bankId,
                'question_options': [
                  for (final o in q.options)
                    {'id': o.id, 'body': o.body, 'sort_order': o.sortOrder},
                ],
              }
          ]));
    } catch (_) {}
  }

  Future<List<ExamQuestion>> _savedQuestions(String examId) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_qsKey(examId));
      if (raw == null) return const [];
      final l = jsonDecode(raw);
      if (l is! List) return const [];
      return [
        for (final e in l)
          if (e is Map) ExamQuestion.fromMap(Map<String, dynamic>.from(e)),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _restoreDraft(String attemptId) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_draftKey(attemptId));
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      final sel = m['selected'];
      if (sel is Map) {
        for (final e in sel.entries) {
          final v = e.value;
          if (v is List) {
            _selected['${e.key}'] = {for (final x in v) '$x'};
          }
        }
      }
      final tx = m['texts'];
      if (tx is Map) {
        for (final e in tx.entries) {
          _texts['${e.key}'] = '${e.value}';
        }
      }
      _restoredDeadline = DateTime.tryParse('${m['deadline'] ?? ''}');
      _restoredStart = DateTime.tryParse('${m['started'] ?? ''}');
    } catch (_) {}
  }

  Future<void> _clearDraft(String attemptId) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_draftKey(attemptId));
    } catch (_) {}
  }

  Future<void> _submit({bool fromTimer = false}) async {
    if (_submitting) return;
    final s = S.of(context);
    if (!fromTimer) {
      // Review before submitting (spec S33): answered/unanswered per
      // question, tap a number to jump back to that question.
      final questions = _questions ?? const <ExamQuestion>[];
      final go = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: .6,
          maxChildSize: .9,
          builder: (ctx, controller) => _ReviewSheet(
            questions: questions,
            isAnswered: _isAnswered,
            scrollController: controller,
            onJumpTo: (q) {
              Navigator.pop(ctx, false);
              final key = _keys[q.id];
              final ctx2 = key?.currentContext;
              if (ctx2 != null) {
                Scrollable.ensureVisible(
                  ctx2,
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeInOut,
                );
              }
            },
          ),
        ),
      );
      if (go != true) return;
    }
    setState(() => _submitting = true);
    _timer?.cancel();
    try {
      final result = await ExamsRepository.submitAttempt(
        attemptId: _attemptId!,
        exam: widget.exam,
        questions: _questions!,
        selected: _selected,
        texts: _texts,
      );
      // Counts for the result card (objective questions only).
      var correctCount = 0, incorrectCount = 0, skippedCount = 0;
      for (final q in _questions!) {
        if (q.type == 'essay') continue;
        final chosen = _selected[q.id] ?? const <String>{};
        final given = (q.type == 'fill_blank')
            ? (_texts[q.id] ?? '').trim()
            : (chosen.isEmpty ? '' : 'x');
        if (given.isEmpty) {
          skippedCount++;
          continue;
        }
        final right = q.options
            .where((o) => o.isCorrect)
            .map((o) => q.type == 'fill_blank'
                ? o.body.trim().toLowerCase()
                : o.id)
            .toSet();
        final srv = ExamsRepository.lastResults;
        final isRight = srv != null
            ? srv[q.id] == true
            : switch (q.type) {
                'multi' => chosen.length == right.length && chosen.containsAll(right),
                'fill_blank' => right.contains(given.toLowerCase()),
                _ => chosen.length == 1 && right.contains(chosen.first),
              };
        if (isRight) {
          correctCount++;
        } else {
          incorrectCount++;
        }
      }
      await _clearDraft(_attemptId!);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ExamResultScreen(
          exam: widget.exam,
          score: result.score,
          maxScore: result.maxScore,
          passed: result.passed,
          correct: correctCount,
          incorrect: incorrectCount,
          unanswered: skippedCount,
          elapsed: DateTime.now().difference(_startedAt),
        ),
      ));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      // Never leave a student at 0:00 with a failed submit and no way back:
      // the snackbar itself retries.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(s.t('generic_error')),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: s.t('retry'),
          onPressed: () => _submit(fromTimer: true),
        ),
      ));
    }
  }

  String get _clock {
    final m = (_secondsLeft ~/ 60).toString().padLeft(2, '0');
    final sec = (_secondsLeft % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final questions = _questions;
    // Leaving mid-exam throws away everything answered so far: ask first.
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(s.t('exam_leave_q')),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(s.t('cancel'))),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(s.t('exam_leave_yes'))),
            ],
          ),
        );
        if (leave == true && mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(widget.exam.title),
        actions: [
          if (_timer != null && _secondsLeft > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 16),
              child: Center(
                child: _TimerPill(
                    clock: _clock, urgent: _secondsLeft < 60),
              ),
            ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(s.t('generic_error'), textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () {
                      setState(() => _error = null);
                      _start();
                    },
                    child: Text(s.t('retry')),
                  ),
                ]),
              ),
            )
          : questions == null
              ? const Center(child: CircularProgressIndicator())
              : questions.isEmpty
                  ? Center(child: Text(s.t('no_questions')))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                      itemCount: questions.length + 1,
                      itemBuilder: (context, i) {
                        if (i == questions.length) {
                          return Padding(
                            padding:
                                const EdgeInsets.symmetric(vertical: 16),
                            child: FilledButton(
                              onPressed: _submitting ? null : _submit,
                              child: _submitting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : Text(s.t('submit_exam')),
                            ),
                          );
                        }
                        final q = questions[i];
                        return _QuestionCard(
                          key: _keys.putIfAbsent(q.id, GlobalKey.new),
                          index: i,
                          question: q,
                          selected: _selected,
                          texts: _texts,
                          onChanged: () {
                            setState(() {});
                            _saveDraft();
                          },
                        );
                      },
                    ),
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    super.key,
    required this.index,
    required this.question,
    required this.selected,
    required this.texts,
    required this.onChanged,
  });

  final int index;
  final ExamQuestion question;
  final Map<String, Set<String>> selected;
  final Map<String, String> texts;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final chosen = selected[question.id] ?? <String>{};
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${S.of(context).t('question_counter')} ${index + 1}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              question.body,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            if (question.type == 'mcq' || question.type == 'true_false')
              Column(
                children: question.options
                    .map((o) => _OptionButton(
                          label: o.body,
                          selected: chosen.contains(o.id),
                          multi: false,
                          onTap: () {
                            selected[question.id] = {o.id};
                            onChanged();
                          },
                        ))
                    .toList(),
              )
            else if (question.type == 'multi')
              ...question.options.map((o) => _OptionButton(
                    label: o.body,
                    selected: chosen.contains(o.id),
                    multi: true,
                    onTap: () {
                      final set = selected.putIfAbsent(question.id, () => {});
                      if (set.contains(o.id)) {
                        set.remove(o.id);
                      } else {
                        set.add(o.id);
                      }
                      onChanged();
                    },
                  ))
            else ...[
              StatefulBuilder(builder: (ctx, setW) {
                final words = (texts[question.id] ?? '')
                    .trim()
                    .split(RegExp(r'\s+'))
                    .where((w) => w.isNotEmpty)
                    .length;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      initialValue: texts[question.id],
                      minLines: question.type == 'essay' ? 5 : 1,
                      maxLines: question.type == 'essay' ? 10 : 1,
                      decoration: InputDecoration(
                        hintText: question.type == 'essay'
                            ? s.t('type_answer')
                            : s.t('type_short_answer'),
                      ),
                      onChanged: (v) {
                        texts[question.id] = v;
                        if (question.type == 'essay') setW(() {});
                      },
                    ),
                    if (question.type == 'essay')
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(children: [
                          Text('$words ${s.t('words_unit')}',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(s.t('essay_review_note'),
                                style: Theme.of(context).textTheme.bodySmall),
                          ),
                        ]),
                      ),
                  ],
                );
              }),
            ],
          ],
        ),
      ),
    );
  }
}

/// Countdown pill like the exam design reference.
class _TimerPill extends StatelessWidget {
  const _TimerPill({required this.clock, required this.urgent});

  final String clock;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final color = urgent
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: .35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            clock,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Accent score box with band colors (excellent/good/average/weak) like the
/// result-screen reference.
class _ScoreBox extends StatelessWidget {
  const _ScoreBox({required this.score, required this.maxScore});

  final double score;
  final double maxScore;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final pct = maxScore > 0 ? score / maxScore * 100 : 0.0;
    final (band, bandColor) = pct >= 80
        ? (s.t('band_excellent'), const Color(0xFF2E9E5B))
        : pct >= 60
            ? (s.t('band_good'), const Color(0xFF1E88E5))
            : pct >= 40
                ? (s.t('band_average'), const Color(0xFFF29900))
                : (s.t('band_weak'), const Color(0xFFE53935));
    final hero = pct >= 60 ? const Color(0xFF16A34A) : const Color(0xFFDC2626);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
      decoration: BoxDecoration(
        color: hero,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          SizedBox(
            width: 130,
            height: 130,
            child: Stack(alignment: Alignment.center, children: [
              SizedBox(
                width: 130,
                height: 130,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: (pct / 100).clamp(0.0, 1.0)),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => CircularProgressIndicator(
                    value: v,
                    strokeWidth: 11,
                    strokeCap: StrokeCap.round,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                  ),
                ),
              ),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${pct.toStringAsFixed(0)}%',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.w800)),
                Text('${score.toStringAsFixed(1)} / ${maxScore.toStringAsFixed(1)}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ]),
            ]),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(band,
                style: TextStyle(
                    color: hero, fontWeight: FontWeight.w800, fontSize: 14)),
          ),
        ],
      ),
    );
  }
}

/// Big colored number + label for the result dialog (reference: results
/// screen's correct/incorrect/unanswered row).
class _OptionButton extends StatelessWidget {
  const _OptionButton({
    required this.label,
    required this.selected,
    required this.multi,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool multi;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? scheme.primary
            : scheme.primary.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(
                  selected
                      ? (multi
                          ? Icons.check_box
                          : Icons.radio_button_checked)
                      : (multi
                          ? Icons.check_box_outline_blank
                          : Icons.radio_button_off),
                  size: 20,
                  color: selected ? Colors.white : scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: selected ? Colors.white : null,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Big colored number + label for the result dialog (reference: results
/// screen's correct/incorrect/unanswered row).
class _ResultCount extends StatelessWidget {
  const _ResultCount({
    required this.value,
    required this.label,
    required this.color,
  });

  final int value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          '$value',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// Review-before-submit sheet (spec S33).
class _ReviewSheet extends StatelessWidget {
  const _ReviewSheet({
    required this.questions,
    required this.isAnswered,
    required this.scrollController,
    required this.onJumpTo,
  });

  final List<ExamQuestion> questions;
  final bool Function(ExamQuestion) isAnswered;
  final ScrollController scrollController;
  final void Function(ExamQuestion) onJumpTo;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final answered = questions.where(isAnswered).length;
    final unanswered = questions.length - answered;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.t('review_before_submit'),
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              Chip(
                avatar: const Icon(Icons.check_circle,
                    size: 18, color: Color(0xFF2E9E5B)),
                label: Text('$answered ${s.t('answered_label')}'),
              ),
              Chip(
                avatar: const Icon(Icons.radio_button_unchecked,
                    size: 18, color: Color(0xFFF29900)),
                label: Text('$unanswered ${s.t('unanswered_label')}'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: GridView.builder(
              controller: scrollController,
              gridDelegate:
                  const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 6,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: questions.length,
              itemBuilder: (context, i) {
                final q = questions[i];
                final done = isAnswered(q);
                final color = done
                    ? const Color(0xFF2E9E5B)
                    : const Color(0xFFF29900);
                return InkWell(
                  onTap: () => onJumpTo(q),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: color),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                          color: color, fontWeight: FontWeight.bold),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Text(s.t('submit_confirm'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(s.t('back_to_exam')),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(s.t('submit')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
