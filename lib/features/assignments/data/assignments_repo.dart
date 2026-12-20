import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/disk_cache.dart';
import '../../../core/tenant.dart';

class Assignment {
  Assignment({
    required this.id,
    required this.courseId,
    required this.title,
    this.description = '',
    this.attachmentUrl,
    this.availableFrom,
    this.dueAt,
    this.maxPoints = 10,
    this.allowLate = false,
    this.mySubmission,
  });

  final String id;
  final String courseId;
  final String title;
  final String description;
  final String? attachmentUrl;
  final DateTime? availableFrom;
  final DateTime? dueAt;
  final double maxPoints;
  final bool allowLate;

  /// Filled for the current user when fetched from the student side.
  Submission? mySubmission;

  bool get isOpen {
    final now = DateTime.now();
    if (availableFrom != null && now.isBefore(availableFrom!)) return false;
    return true;
  }

  bool get isOverdue {
    final now = DateTime.now();
    return dueAt != null && now.isAfter(dueAt!);
  }

  bool get canSubmit => isOpen && (!isOverdue || allowLate);

  factory Assignment.fromMap(Map<String, dynamic> m) => Assignment(
        id: m['id'] as String,
        courseId: m['course_id'] as String,
        title: (m['title'] as String?) ?? '',
        description: (m['description'] as String?) ?? '',
        attachmentUrl: m['attachment_url'] as String?,
        availableFrom: m['available_from'] != null
            ? DateTime.tryParse(m['available_from'] as String)
            : null,
        dueAt: m['due_at'] != null
            ? DateTime.tryParse(m['due_at'] as String)
            : null,
        maxPoints: (m['max_points'] as num?)?.toDouble() ?? 10,
        allowLate: (m['allow_late'] as bool?) ?? false,
      );
}

class Submission {
  Submission({
    required this.id,
    required this.assignmentId,
    required this.userId,
    this.textAnswer = '',
    this.linkUrl,
    this.filePath,
    required this.status,
    this.score,
    this.feedback,
    required this.submittedAt,
    this.studentName,
  });

  final String id;
  final String assignmentId;
  final String userId;
  final String textAnswer;
  final String? linkUrl;

  /// Path inside the private `submissions` storage bucket, if a file was
  /// uploaded with this submission.
  final String? filePath;
  final String status;
  final double? score;
  final String? feedback;
  final DateTime submittedAt;

  /// Admin side: filled from the profiles embed.
  final String? studentName;

  bool get isGraded => status == 'graded';

  factory Submission.fromMap(Map<String, dynamic> m) {
    final profile = m['profiles'];
    return Submission(
      id: m['id'] as String,
      assignmentId: m['assignment_id'] as String,
      userId: m['user_id'] as String,
      textAnswer: (m['text_answer'] as String?) ?? '',
      linkUrl: m['link_url'] as String?,
      filePath: m['file_path'] as String?,
      status: (m['status'] as String?) ?? 'submitted',
      score: (m['score'] as num?)?.toDouble(),
      feedback: m['feedback'] as String?,
      submittedAt:
          DateTime.tryParse((m['submitted_at'] ?? '').toString())?.toLocal() ??
              DateTime.now(),
      studentName: profile is Map ? profile['full_name'] as String? : null,
    );
  }
}

class AssignmentsRepository {
  AssignmentsRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  /// Course assignments with the current user's submission merged in.
  static Future<List<Assignment>> fetchForCourse(String courseId) async {
    final uid = _c.auth.currentUser?.id;
    final rows = await _c
        .from('assignments')
        .select()
        .eq('course_id', courseId)
        .order('due_at', ascending: true)
        .timeout(const Duration(seconds: 20));
    final assignments = rows.map(Assignment.fromMap).toList();
    var subRows = <Map<String, dynamic>>[];
    if (uid != null && assignments.isNotEmpty) {
      final subs = await _c
          .from('assignment_submissions')
          .select()
          .eq('user_id', uid)
          .inFilter('assignment_id', assignments.map((a) => a.id).toList())
          .timeout(const Duration(seconds: 20));
      subRows = [for (final s in subs) Map<String, dynamic>.from(s)];
      final byId = {
        for (final s in subRows.map(Submission.fromMap)) s.assignmentId: s
      };
      for (final a in assignments) {
        a.mySubmission = byId[a.id];
      }
    }
    // Keep this course's assignments on the device, with the student's own
    // submission, so reopening it with no signal still shows them.
    DiskCache.save('assignments_$courseId', <Map<String, dynamic>>[
      {
        'kind': 'assignments',
        'rows': [for (final r in rows) Map<String, dynamic>.from(r)],
      },
      {'kind': 'subs', 'rows': subRows},
    ]);
    return assignments;
  }

  /// The device copy of one course's assignments, with the student's own
  /// submission merged back in the same way as the live read.
  static Future<List<Assignment>> savedForCourse(String courseId) async {
    final saved = await DiskCache.load('assignments_$courseId');
    if (saved.isEmpty) return const [];
    final aRows = <Map<String, dynamic>>[];
    final sRows = <Map<String, dynamic>>[];
    for (final r in saved) {
      if (r['rows'] is! List) continue;
      for (final m in r['rows'] as List) {
        if (m is! Map) continue;
        if (r['kind'] == 'assignments') {
          aRows.add(Map<String, dynamic>.from(m));
        } else if (r['kind'] == 'subs') {
          sRows.add(Map<String, dynamic>.from(m));
        }
      }
    }
    if (aRows.isEmpty) return const [];
    final out = <Assignment>[];
    try {
      for (final m in aRows) {
        out.add(Assignment.fromMap(m));
      }
    } catch (_) {
      return const [];
    }
    if (sRows.isNotEmpty) {
      final byId = <String, Submission>{};
      for (final m in sRows) {
        try {
          final sub = Submission.fromMap(m);
          byId[sub.assignmentId] = sub;
        } catch (_) {}
      }
      for (final a in out) {
        a.mySubmission = byId[a.id];
      }
    }
    return out;
  }

  /// Create or update the current user's submission.
  static Future<void> submit({
    required Assignment assignment,
    required String textAnswer,
    String? linkUrl,
    String? filePath,
  }) async {
    final uid = _c.auth.currentUser!.id;
    final late = assignment.isOverdue;
    final saved = await _c.from('assignment_submissions').upsert({
      'assignment_id': assignment.id,
      'user_id': uid,
      'tenant_id': TenantContext.id,
      'text_answer': textAnswer,
      'link_url':
          (linkUrl == null || linkUrl.trim().isEmpty) ? null : linkUrl.trim(),
      'file_path':
          (filePath == null || filePath.trim().isEmpty) ? null : filePath.trim(),
      'status': late ? 'late' : 'submitted',
      'submitted_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    }, onConflict: 'assignment_id,user_id').select('assignment_id');
    // RLS turns a refused upsert that lands as an UPDATE into zero rows and no
    // error at all, and the screen would then say the work was handed in while
    // nothing was written. An empty result is a failed save.
    if (saved.isEmpty) throw Exception('submission_not_saved');
  }

  /// Upload a submission file to the private submissions bucket and return
  /// its storage path (<uid>/<assignment_id>/<filename>).
  static Future<String> uploadSubmissionFile({
    required String assignmentId,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final uid = _c.auth.currentUser!.id;
    final dir = '$uid/$assignmentId';
    try {
      final path = '$dir/$fileName';
      await _c.storage.from('submissions').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(upsert: true),
          );
      return path;
    } catch (_) {
      // Writing over a file the student already uploaded is an UPDATE on
      // storage.objects, and the database has no UPDATE rule for this bucket
      // yet: only INSERT. So picking the same file name a second time is
      // refused, and the screen could only answer with a bare error. The same
      // answer under a second name is stored next to the first, which is what
      // replacing it means for the student - the newest file is the one the
      // submission row points at. One retry, then the real error is raised.
      final path = '$dir/${_secondName(fileName)}';
      await _c.storage.from('submissions').uploadBinary(
            path,
            bytes,
            fileOptions: const FileOptions(upsert: true),
          );
      return path;
    }
  }

  /// 'essay.pdf' -> 'essay-2.pdf', and a name already ending in -2 goes to -3,
  /// so a third attempt does not collide with the second.
  static String _secondName(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    final ext = dot > 0 ? fileName.substring(dot) : '';
    final m = RegExp(r'^(.*)-(\d+)$').firstMatch(stem);
    if (m != null) {
      final n = int.tryParse(m.group(2) ?? '') ?? 1;
      return '${m.group(1)}-${n + 1}$ext';
    }
    return '$stem-2$ext';
  }

  /// Short-lived signed URL to open a submission file (owner or admin).
  static Future<String> signedSubmissionUrl(String path) =>
      _c.storage.from('submissions').createSignedUrl(path, 300);

  // ---------- admin ----------

  static Future<List<Submission>> fetchSubmissions(String assignmentId) async {
    final rows = await _c
        .from('assignment_submissions')
        .select('*, profiles(full_name)')
        .eq('assignment_id', assignmentId)
        .order('submitted_at', ascending: false);
    DiskCache.save('subs_$assignmentId', [
      for (final m in rows) Map<String, dynamic>.from(m as Map),
    ]);
    return rows.map(Submission.fromMap).toList();
  }

  /// The device copy of one assignment's submissions, for the grading list.
  static Future<List<Submission>> savedSubmissions(String assignmentId) async {
    final rows = await DiskCache.load('subs_$assignmentId');
    if (rows.isEmpty) return const [];
    try {
      return [for (final m in rows) Submission.fromMap(m)];
    } catch (_) {
      return const [];
    }
  }

  static Future<String> createAssignment(Map<String, dynamic> values) async {
    final row = await _c
        .from('assignments')
        .insert({
          ...values,
          // assignments.tenant_id defaults to the original EduSpace tenant
          // (default_tenant_id() is a fixed uuid), so an assignment created in
          // a second organization was filed under the first: it was missing
          // from that organization's export and would have gone with a wipe of
          // the other one. The course is what the row rule checks, so nothing
          // refused it.
          if (!values.containsKey('tenant_id')) 'tenant_id': TenantContext.id,
          'created_by': _c.auth.currentUser?.id,
        })
        .select('id')
        .single();
    return row['id'] as String;
  }

  static Future<void> updateAssignment(
      String id, Map<String, dynamic> values) async {
    final rows = await _c
        .from('assignments')
        .update(values)
        .eq('id', id)
        .select('id');
    if ((rows as List).isEmpty) throw Exception('assignment not updated');
  }

  static Future<void> deleteAssignment(String id) async {
    final done = await _c.from('assignments').delete().eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('assignment not deleted');
  }

  /// Grade a submission and notify the student. The row is read back first:
  /// a refused update used to leave the submission ungraded while the student
  /// still got the "your assignment was graded" notification.
  static Future<void> grade({
    required Submission submission,
    required double score,
    String? feedback,
    String? assignmentTitle,
  }) async {
    final saved = await _c.from('assignment_submissions').update({
      'status': 'graded',
      'score': score,
      'feedback':
          (feedback == null || feedback.trim().isEmpty) ? null : feedback.trim(),
      'graded_by': _c.auth.currentUser?.id,
      'graded_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', submission.id).select('id');
    if ((saved as List).isEmpty) throw Exception('submission not graded');
    try {
      await _c.from('notifications').insert({
        'user_id': submission.userId,
        'tenant_id': TenantContext.id,
        'title': 'تم تقييم تكليفك',
        'body':
            '${assignmentTitle ?? ''} — $score',
        'type': 'courses',
      });
    } catch (_) {}
  }
}
