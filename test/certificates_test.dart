import 'package:eduspace_app/features/certificates/data/certificates_repo.dart';
import 'package:eduspace_app/features/certificates/qr_scan.dart';
import 'package:flutter_test/flutter_test.dart';

/// The certificate list groups the Arabic and English copies of the same
/// certificate into one entry, so the student picks a language instead of
/// seeing the same course twice. These tests pin the grouping key and the
/// language pick.
Certificate _cert({
  required String id,
  required String courseId,
  String lang = 'ar',
  String? examId,
}) =>
    Certificate(
      id: id,
      courseId: courseId,
      certificateNumber: 'EDU-2026-$id',
      studentName: 'Student',
      courseTitle: 'Course $courseId',
      status: 'valid',
      issuedAt: DateTime(2026, 1, 1),
      lang: lang,
      examId: examId,
    );

void main() {
  test('the two languages of one course certificate are one group', () {
    final groups = groupCertsByCourse([
      _cert(id: 'a1', courseId: 'c1'),
      _cert(id: 'a2', courseId: 'c1', lang: 'en'),
      _cert(id: 'b1', courseId: 'c2'),
    ]);
    expect(groups.length, 2);
    final c1 = groups.firstWhere((g) => g.any((c) => c.courseId == 'c1'));
    expect(c1.length, 2);
    expect(c1.map((c) => c.lang).toSet(), {'ar', 'en'});
  });

  test('an exam certificate is grouped by its exam, not its course', () {
    final groups = groupCertsByCourse([
      _cert(id: 'e1', courseId: 'c1', examId: 'x1'),
      _cert(id: 'e2', courseId: 'c1', examId: 'x1', lang: 'en'),
      _cert(id: 'c1ar', courseId: 'c1'),
    ]);
    expect(groups.length, 2);
    final exam = groups.firstWhere((g) => g.first.examId == 'x1');
    expect(exam.length, 2);
    final course = groups.firstWhere((g) => g.first.examId == null);
    expect(course.length, 1);
  });

  test('the pick returns the reader language, else the first copy', () {
    final g = [
      _cert(id: 'ar1', courseId: 'c1'),
      _cert(id: 'en1', courseId: 'c1', lang: 'en'),
    ];
    expect(pickCertLang(g, 'en').id, 'en1');
    expect(pickCertLang(g, 'ar').id, 'ar1');
    expect(pickCertLang(g, 'fr').id, 'ar1');
  });

  test('an unknown language on the row reads as Arabic', () {
    final m = {
      'id': 'z1',
      'course_id': 'c1',
      'certificate_number': 'EDU-2026-Z1',
      'student_name': 'Student',
      'course_title': 'Course',
      'status': 'valid',
      'lang': 'de',
      'issued_at': '2026-01-01T00:00:00Z',
    };
    expect(Certificate.fromMap(m).lang, 'ar');
    expect(Certificate.fromMap({...m, 'lang': 'en'}).lang, 'en');
  });

  test('a pasted verify link, a bare number and a QR text all give the number',
      () {
    const n = 'EDU-2026-AB12CD';
    expect(
        QrScan.numberFrom(
            'https://x.supabase.co/rest/v1/rpc/verify_certificate'
            '?apikey=k&p_number=$n'),
        n);
    expect(QrScan.numberFrom(n), n);
    expect(QrScan.numberFrom('certificate $n issued'), n);
    expect(QrScan.numberFrom('   '), isNull);
    expect(QrScan.numberFrom('two words here'), isNull);
  });
}
