import '../../../core/disk_cache.dart';
import '../../../core/scoped_cache.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/tenant.dart';

import 'exam_models.dart';

/// Supabase access for exams. RLS is the real gate.
class ExamsRepository {
  ExamsRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  static String get _uid => _c.auth.currentUser!.id;

  /// Published exams with the current user's attempt counts and best score.
  static final Map<String, List<Exam>> _exCache = {};
  static final Map<String, DateTime> _exAt = {};
  static final Map<String, Future<List<Exam>>> _exBusy = {};

  static void forgetExams() {
    _exCache.clear();
  }

  /// Exams and Schedule ask at the same time: one request each, 45 s.
  static Future<List<Exam>> fetchExams({bool lessonQuizzes = false}) {
    final k = '${_c.auth.currentUser?.id}|${TenantContext.id}|$lessonQuizzes';
    final at = _exAt[k];
    if (_exCache[k] != null &&
        at != null &&
        DateTime.now().difference(at).inSeconds < 45) {
      return Future.value(_exCache[k]!);
    }
    final busy = _exBusy[k];
    if (busy != null) return busy;
    final f = _fetchExamsRaw(lessonQuizzes: lessonQuizzes).then((r) {
      _exCache[k] = r;
      _exAt[k] = DateTime.now();
      return r;
    });
    _exBusy[k] = f;
    f.whenComplete(() {
      if (identical(_exBusy[k], f)) _exBusy.remove(k);
    });
    return f;
  }

  static Future<List<Exam>> _fetchExamsRaw({bool lessonQuizzes = false}) async {
    final base = _c
        .from('exams')
        .select()
        .eq('status', 'published')
        .eq('tenant_id', TenantContext.id);
    final both = await Future.wait<dynamic>([
      (lessonQuizzes
              ? base.not('lesson_id', 'is', null)
              : base.filter('lesson_id', 'is', null))
          .order('created_at', ascending: false)
          .limit(lessonQuizzes ? 200 : 50)
          .timeout(const Duration(seconds: 20)),
      _c
          .from('exam_attempts')
          .select('exam_id,score,max_score,status')
          .eq('user_id', _uid)
          .eq('tenant_id', TenantContext.id)
          .timeout(const Duration(seconds: 20)),
    ]);
    final rows = both[0] as List;
    final attempts = both[1] as List;
    final byExam = <String, List<Map<String, dynamic>>>{};
    for (final a in attempts) {
      byExam.putIfAbsent(a['exam_id'] as String, () => []).add(a);
    }
    // Keep the main exams tab on the device: the next cold start shows it
    // before the network answers, and when there is no network at all.
    if (!lessonQuizzes) {
      DiskCache.save('exams', [
        for (final m in rows)
          if (m is Map)
            {
              'row': Map<String, dynamic>.from(m),
              'att': byExam['${m['id']}'] ?? const [],
            }
      ]);
    }
    return [
      for (final m in rows)
        _buildExam(Map<String, dynamic>.from(m as Map),
            byExam['${m['id']}'] ?? const []),
    ];
  }

  /// One exam with the current user's attempt state folded in.
  static Exam _buildExam(
      Map<String, dynamic> m, List<Map<String, dynamic>> all) {
    final exam = Exam.fromMap(m);
    // A started-but-not-handed-in attempt is not a used attempt; it is the
    // one the card offers to continue.
    final mine = [
      for (final a in all)
        if ('${a['status']}' != 'in_progress') a
    ];
    final open = all.length > mine.length;
    double? best;
    double? bestMax;
    for (final a in mine) {
      final score = (a['score'] as num?)?.toDouble();
      if (score != null && (best == null || score > best)) {
        best = score;
        bestMax = (a['max_score'] as num?)?.toDouble();
      }
    }
    return Exam(
      id: exam.id,
      title: exam.title,
      description: exam.description,
      courseId: exam.courseId,
      durationMinutes: exam.durationMinutes,
      passGrade: exam.passGrade,
      maxAttempts: exam.maxAttempts,
      shuffleQuestions: exam.shuffleQuestions,
      status: exam.status,
      availableFrom: exam.availableFrom,
      availableUntil: exam.availableUntil,
      attemptCount: mine.length,
      hasOpenAttempt: open,
      bestScore: best,
      bestMaxScore: bestMax,
      imageUrl: exam.imageUrl,
      certificateEnabled: exam.certificateEnabled,
      certificatePercent: exam.certificatePercent,
      isFinal: exam.isFinal,
      showAnswers: exam.showAnswers,
    );
  }

  /// The device copy of the exams tab: shown at once on a cold start while
  /// the live list is still loading.
  static Future<List<Exam>> savedExams() async {
    final rows = await DiskCache.load('exams');
    if (rows.isEmpty) return const [];
    final out = <Exam>[];
    for (final m in rows) {
      try {
        final row = m['row'];
        if (row is! Map) continue;
        final att = m['att'];
        final attempts = <Map<String, dynamic>>[
          if (att is List)
            for (final a in att)
              if (a is Map) Map<String, dynamic>.from(a)
        ];
        out.add(_buildExam(Map<String, dynamic>.from(row), attempts));
      } catch (_) {}
    }
    return out;
  }

  /// The exam's questions in order (shuffled if the exam says so).
  static Future<List<ExamQuestion>> fetchQuestions(Exam exam) async {
    // Students get questions without the right answers (views from the
    // security SQL). Falls back to the old read when the views do not exist.
    try {
      final qs = await _fetchStudentQuestions(exam);
      if (exam.shuffleQuestions) qs.shuffle();
      return qs;
    } catch (_) {}
    final links = await _c
        .from('exam_questions')
        .select('sort_order, questions(*, question_options(*))')
        .eq('exam_id', exam.id)
        .order('sort_order');
    final questions = links
        .map((l) =>
            ExamQuestion.fromMap(Map<String, dynamic>.from(l['questions'] as Map)))
        .toList();
    if (exam.shuffleQuestions) questions.shuffle();
    return questions;
  }

  static bool _missing(Object e) {
    final m = '$e';
    return m.contains('PGRST202') ||
        m.contains('PGRST205') ||
        m.contains('Could not find') ||
        m.contains('does not exist') ||
        m.contains('42883') ||
        m.contains('42P01');
  }

  static Future<List<ExamQuestion>> _fetchStudentQuestions(Exam exam) async {
    final links = await _c
        .from('exam_questions')
        .select('question_id, sort_order')
        .eq('exam_id', exam.id)
        .order('sort_order');
    final ids = [for (final l in links) '${l['question_id']}'];
    if (ids.isEmpty) return <ExamQuestion>[];
    final res = await Future.wait<dynamic>([
      _c.from('student_questions').select('id,type,body,points,bank_id').inFilter('id', ids),
      _c
          .from('student_question_options')
          .select('id,question_id,body,sort_order')
          .inFilter('question_id', ids),
    ]);
    final qrows = <String, Map<String, dynamic>>{
      for (final q in res[0] as List)
        '${(q as Map)['id']}': Map<String, dynamic>.from(q),
    };
    if (qrows.isEmpty) throw Exception('student_questions empty');
    final opts = <String, List<Map<String, dynamic>>>{};
    for (final o in res[1] as List) {
      final m = Map<String, dynamic>.from(o as Map);
      (opts['${m['question_id']}'] ??= []).add(m);
    }
    final out = <ExamQuestion>[];
    for (final id in ids) {
      final q = qrows[id];
      if (q == null) continue;
      out.add(ExamQuestion.fromMap({...q, 'question_options': opts[id] ?? const []}));
    }
    return out;
  }

  /// Per-question result of the last server-graded submit (question id ->
  /// correct). Null when the old client-side grading was used.
  static Map<String, bool?>? lastResults;

  /// Start an attempt row; returns its id.
  static Future<String> startAttempt(String examId) async {
    forgetExams();
    try {
      final r = await _c.rpc('start_exam_attempt', params: {'p_exam': examId});
      if (r != null && '$r'.isNotEmpty) return '$r';
    } catch (e) {
      if (!_missing(e)) rethrow;
    }
    final row = await _c
        .from('exam_attempts')
        .insert({
          'exam_id': examId,
          'user_id': _uid,
          'tenant_id': TenantContext.id,
        })
        .select('id')
        .single();
    return row['id'] as String;
  }

  /// Latest finished attempt with questions and the student's answers,
  /// for the post-exam review screen (spec S35).
  static Future<
      ({
        Map<String, dynamic> attempt,
        List<ExamQuestion> questions,
        Map<String, Map<String, dynamic>> answers,
      })?> fetchReview(Exam exam) async {
    try {
      final r = await _fetchReviewServer(exam);
      return r;
    } catch (e) {
      if (!_missing(e)) rethrow;
    }
    final attempts = await _c
        .from('exam_attempts')
        .select('id, score, max_score, passed, submitted_at')
        .eq('exam_id', exam.id)
        .eq('user_id', _uid)
        .neq('status', 'in_progress')
        .order('submitted_at', ascending: false)
        .limit(1);
    if (attempts.isEmpty) return null;
    final attempt = Map<String, dynamic>.from(attempts.first as Map);
    final answerRows = await _c
        .from('answers')
        .select(
            'question_id, selected_option_ids, text_answer, is_correct, points_awarded')
        .eq('attempt_id', attempt['id'] as String);
    final answers = <String, Map<String, dynamic>>{
      for (final a in answerRows)
        (a['question_id'] as String): Map<String, dynamic>.from(a as Map),
    };
    final links = await _c
        .from('exam_questions')
        .select('sort_order, questions(*, question_options(*))')
        .eq('exam_id', exam.id)
        .order('sort_order');
    final questions = links
        .map((l) => ExamQuestion.fromMap(
            Map<String, dynamic>.from(l['questions'] as Map)))
        .toList();
    return (attempt: attempt, questions: questions, answers: answers);
  }

  static Future<
      ({
        Map<String, dynamic> attempt,
        List<ExamQuestion> questions,
        Map<String, Map<String, dynamic>> answers,
      })?> _fetchReviewServer(Exam exam) async {
    final attempts = await _c
        .from('exam_attempts')
        .select('id')
        .eq('exam_id', exam.id)
        .eq('user_id', _uid)
        .neq('status', 'in_progress')
        .order('submitted_at', ascending: false)
        .limit(1);
    if (attempts.isEmpty) return null;
    final r = await _c
        .rpc('get_attempt_review', params: {'p_attempt': '${attempts.first['id']}'});
    final data = r is List && r.isNotEmpty ? r.first : r;
    if (data is! Map) throw Exception('PGRST202 review');
    final attempt = Map<String, dynamic>.from((data['attempt'] as Map?) ?? const {});
    final questions = <ExamQuestion>[];
    final answers = <String, Map<String, dynamic>>{};
    for (final q in (data['questions'] as List? ?? const [])) {
      final m = Map<String, dynamic>.from(q as Map);
      final opts = m['options'] ?? m['question_options'] ?? const [];
      questions.add(ExamQuestion.fromMap({...m, 'question_options': opts}));
      final a = m['my_answer'];
      if (a is Map) answers['${m['id']}'] = Map<String, dynamic>.from(a);
    }
    return (attempt: attempt, questions: questions, answers: answers);
  }

  /// Grade objective questions locally against the options already fetched
  /// (RLS exposes them for published exams), store answers, close the attempt.
  /// Essay answers are stored ungraded for a later review stage.
  static Future<({double score, double maxScore, bool passed})> submitAttempt({
    required String attemptId,
    required Exam exam,
    required List<ExamQuestion> questions,
    required Map<String, Set<String>> selected,
    required Map<String, String> texts,
  }) async {
    forgetExams();
    ScopedCache.invalidateAll();
    lastResults = null;
    // Server grading (security SQL): the phone only sends the answers.
    try {
      final payload = [
        for (final q in questions)
          {
            'question_id': q.id,
            if (q.type == 'fill_blank' || q.type == 'essay')
              'text_answer': texts[q.id] ?? ''
            else
              'selected_option_ids': (selected[q.id] ?? const <String>{}).toList(),
          }
      ];
      final r = await _c.rpc('submit_exam_attempt',
          params: {'p_attempt': attemptId, 'p_answers': payload});
      final d = r is List && r.isNotEmpty ? r.first : r;
      if (d is Map) {
        final res = <String, bool?>{};
        for (final x in (d['results'] as List? ?? const [])) {
          res['${(x as Map)['question_id']}'] = x['is_correct'] as bool?;
        }
        lastResults = res;
        return (
          score: (d['score'] as num?)?.toDouble() ?? 0,
          maxScore: (d['max_score'] as num?)?.toDouble() ?? 0,
          passed: d['passed'] == true,
        );
      }
    } catch (e) {
      if (!_missing(e)) rethrow;
    }
    var score = 0.0;
    var maxScore = 0.0;
    final answerRows = <Map<String, dynamic>>[];
    for (final q in questions) {
      maxScore += q.points;
      bool? correct;
      var awarded = 0.0;
      if (q.type == 'mcq' || q.type == 'true_false') {
        final chosen = selected[q.id] ?? const <String>{};
        final right = q.options
            .where((o) => o.isCorrect)
            .map((o) => o.id)
            .toSet();
        correct = chosen.length == 1 &&
            right.isNotEmpty &&
            chosen.first == right.first;
        if (correct) awarded = q.points;
        answerRows.add({
          'attempt_id': attemptId,
          'question_id': q.id,
          'selected_option_ids': chosen.toList(),
          'is_correct': correct,
          'points_awarded': awarded,
        });
      } else if (q.type == 'multi') {
        final chosen = selected[q.id] ?? const <String>{};
        final right = q.options
            .where((o) => o.isCorrect)
            .map((o) => o.id)
            .toSet();
        correct = chosen.isNotEmpty &&
            chosen.length == right.length &&
            chosen.containsAll(right);
        if (correct) awarded = q.points;
        answerRows.add({
          'attempt_id': attemptId,
          'question_id': q.id,
          'selected_option_ids': chosen.toList(),
          'is_correct': correct,
          'points_awarded': awarded,
        });
      } else if (q.type == 'fill_blank') {
        final given = (texts[q.id] ?? '').trim().toLowerCase();
        final accepted = q.options
            .where((o) => o.isCorrect)
            .map((o) => o.body.trim().toLowerCase())
            .toList();
        correct = given.isNotEmpty && accepted.contains(given);
        if (correct) awarded = q.points;
        answerRows.add({
          'attempt_id': attemptId,
          'question_id': q.id,
          'text_answer': texts[q.id] ?? '',
          'is_correct': correct,
          'points_awarded': awarded,
        });
      } else {
        // essay: stored for later manual review.
        answerRows.add({
          'attempt_id': attemptId,
          'question_id': q.id,
          'text_answer': texts[q.id] ?? '',
          'is_correct': null,
          'points_awarded': 0,
        });
      }
      score += awarded;
    }
    if (answerRows.isNotEmpty) {
      await _c.from('answers').insert(answerRows);
    }
    final passed = score >= exam.passGrade;
    // This path only runs where the server-side grading function does not
    // exist yet. Read the row back: if the row rules refuse the update, the
    // attempt is still in progress, and telling the student a score would be
    // a lie the retry button could have fixed.
    final saved = await _c.from('exam_attempts').update({
      'status': 'submitted',
      'score': score,
      'max_score': maxScore,
      'passed': passed,
      'submitted_at': DateTime.now().toIso8601String(),
    }).eq('id', attemptId).select('id');
    if (saved.isEmpty) {
      throw Exception('attempt not saved (no permission or missing)');
    }
    return (score: score, maxScore: maxScore, passed: passed);
  }
}
