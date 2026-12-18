import '../../../core/scoped_cache.dart';
import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/disk_cache.dart';

import '../../../core/tenant.dart';

import '../../courses/data/courses_repo.dart';

import '../../tenancy/data/tenancy_repo.dart';

class Certificate {
  Certificate({
    required this.id,
    required this.courseId,
    required this.certificateNumber,
    required this.studentName,
    required this.courseTitle,
    this.hours,
    required this.status,
    required this.issuedAt,
    this.lang = 'ar',
    this.examId,
  });

  final String id;
  final String courseId;
  final String certificateNumber;
  final String studentName;
  final String courseTitle;
  final double? hours;
  final String status;
  final DateTime issuedAt;
  final String lang;
  final String? examId;

  bool get isValid => status == 'valid';

  factory Certificate.fromMap(Map<String, dynamic> m) => Certificate(
        id: m['id'] as String,
        courseId: (m['course_id'] as String?) ?? '',
        certificateNumber: (m['certificate_number'] as String?) ?? '',
        studentName: (m['student_name'] as String?) ?? '',
        courseTitle: (m['course_title'] as String?) ?? '',
        hours: (m['hours'] as num?)?.toDouble(),
        status: (m['status'] as String?) ?? 'valid',
        lang: (m['lang'] as String?) == 'en' ? 'en' : 'ar',
        examId: m['exam_id'] as String?,
        issuedAt:
            DateTime.tryParse((m['issued_at'] ?? '').toString())?.toLocal() ??
                DateTime.now(),
      );
}

/// Certificates: self-issued on 100% completion (RLS enforces eligibility),
/// admin can cancel.
class CertificatesRepository {
  CertificatesRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  static List<Certificate>? _mine;
  static String? _mineUid;
  static DateTime _mineAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<Certificate>>? _mineBusy;

  static void forgetMine() {
    _mine = null;
  }

  /// Shared by the Profile strip and the stats row: one request, 60 s.
  static Future<List<Certificate>> fetchMine() {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return Future.value(<Certificate>[]);
    if (_mine != null &&
        _mineUid == uid &&
        DateTime.now().difference(_mineAt).inSeconds < 60) {
      return Future.value(_mine!);
    }
    if (_mineBusy != null) return _mineBusy!;
    final f = _fetchMineRaw().then((r) {
      _mine = r;
      _mineUid = uid;
      _mineAt = DateTime.now();
      return r;
    });
    _mineBusy = f;
    f.whenComplete(() {
      if (identical(_mineBusy, f)) _mineBusy = null;
    });
    return f;
  }

  static Future<List<Certificate>> _fetchMineRaw() async {
    final uid = _c.auth.currentUser?.id;
    if (uid == null) return [];
    final rows = await _c
        .from('certificates')
        .select()
        .eq('user_id', uid)
        .eq('tenant_id', TenantContext.id)
        .order('issued_at', ascending: false)
        .timeout(const Duration(seconds: 20));
    // Keep a copy on the device so My certificates opens with its cards at
    // once on a cold start.
    DiskCache.save(
        'certificates', [for (final m in rows) Map<String, dynamic>.from(m)]);
    return rows.map(Certificate.fromMap).toList();
  }

  /// The device copy of this student's certificates.
  static Future<List<Certificate>> savedMine() async {
    final rows = await DiskCache.load('certificates');
    if (rows.isEmpty) return const [];
    final out = <Certificate>[];
    for (final m in rows) {
      try {
        out.add(Certificate.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  /// Issues a certificate for a completed course if none exists yet.
  /// Returns the (new or existing) certificate, or null when not eligible.
  static Future<Certificate?> ensureIssued(CourseDetails details) async {
    final user = _c.auth.currentUser;
    if (user == null) return null;
    // Ordered by issued_at and not by lang: lang is not in any migration in
    // this repo (his database got the column from the certificate SQL), so
    // asking the server to sort by it failed the whole query on a database
    // built only from migrations - and that is exactly the database the direct
    // insert below exists for, which made that fallback unreachable. The model
    // still reads lang when the column is there.
    final existing = await _c
        .from('certificates')
        .select()
        .eq('user_id', user.id)
        .eq('course_id', details.course.id)
        .eq('tenant_id', TenantContext.id)
        .order('issued_at');
    if (existing.length >= 2) return Certificate.fromMap(existing.first);
    if (details.percent < 100) return null;
    // Preferred path: the server checks the course rules (completion, exam
    // grade, on/off) and issues. Falls back to a direct insert only when the
    // certificate SQL (part 13) has not been run yet: that same file drops the
    // insert policy, so a deployment without the function is the only one where
    // the insert below is even allowed. Any other failure means the server
    // rules could not be checked, and nothing is written.
    try {
      final r = await _c.rpc('issue_certificate',
          params: {'p_course': details.course.id});
      if (r is List) {
        if (r.isEmpty) return null;
        _freshAfterIssue();
        return Certificate.fromMap(Map<String, dynamic>.from(r.first as Map));
      }
      return existing.isEmpty ? null : Certificate.fromMap(existing.first);
    } catch (e) {
      if (!TenancyRepository.isMissingSchema(e)) {
        return existing.isEmpty ? null : Certificate.fromMap(existing.first);
      }
    }
    final metaName = (user.userMetadata?['full_name'] as String?)?.trim();
    final studentName = (metaName == null || metaName.isEmpty)
        ? (user.email ?? 'Student')
        : metaName;
    if (existing.isNotEmpty) return Certificate.fromMap(existing.first);
    final inserted = await _c
        .from('certificates')
        .insert({
          'user_id': user.id,
          'course_id': details.course.id,
          'certificate_number': _newNumber(),
          'student_name': studentName,
          'tenant_id': TenantContext.id,
          'course_title': details.course.title,
          'hours': details.course.hours,
        })
        .select()
        .single();
    _freshAfterIssue();
    return Certificate.fromMap(inserted);
  }

  /// Every list in the app is cached, so a new certificate has to make them
  /// stale - but only a new one. This used to run on every open of a finished
  /// course page, which made the home, the course list and the profile reload
  /// each time a student merely looked at a course they had completed.
  static void _freshAfterIssue() {
    forgetMine();
    ScopedCache.invalidateAll();
  }

  /// The organization's logo, read once per app run. It lives on the tenant
  /// row (logo_key holds the uploaded image's public URL).
  static String? _orgLogo;
  static bool _orgLogoLoaded = false;

  static Future<String?> orgLogoUrl() async {
    if (_orgLogoLoaded) return _orgLogo;
    try {
      final rows = await _c
          .from('tenants')
          .select('logo_key')
          .eq('id', TenantContext.id)
          .limit(1);
      _orgLogo = rows.isEmpty ? null : (rows.first['logo_key'] as String?);
    } catch (_) {
      _orgLogo = null;
    }
    _orgLogoLoaded = true;
    return _orgLogo;
  }

  /// Called after the admin uploads or removes the organization logo, so the
  /// next certificate drawn uses it without waiting for a restart.
  static void forgetOrgLogo() {
    _orgLogo = null;
    _orgLogoLoaded = false;
  }

  /// Template and look for a course's certificate (course row wins over the
  /// global row), plus the organization's logo. Null when nothing is
  /// configured for this course and there is no organization logo.
  static Future<Map<String, dynamic>?> settingsFor(String courseId) async {
    if (courseId.isEmpty) return null;
    Map<String, dynamic>? out;
    try {
      final rows = await _c
          .from('certificate_settings')
          .select()
          .eq('tenant_id', TenantContext.id)
          .or('course_id.eq.$courseId,course_id.is.null');
      if (rows.isNotEmpty) {
        final list = [for (final r in rows) Map<String, dynamic>.from(r)];
        list.sort((a, b) =>
            (a['course_id'] == null ? 1 : 0) - (b['course_id'] == null ? 1 : 0));
        out = list.first;
      }
    } catch (_) {
      out = null;
    }
    final logo = await orgLogoUrl();
    if (logo == null || logo.isEmpty) return out;
    // The organization's logo is drawn on every certificate, so it rides
    // along even when nothing else is configured for this course.
    return {...?out, 'org_logo_url': logo};
  }

  /// Issues the certificate of a passed exam (server checks the rules).
  static Future<List<Certificate>> issueForExam(String examId) async {
    forgetMine();
    try {
      final r = await _c.rpc('issue_exam_certificate', params: {'p_exam': examId});
      if (r is List) {
        return [for (final m in r) Certificate.fromMap(Map<String, dynamic>.from(m as Map))];
      }
    } catch (_) {}
    return [];
  }

  static String _newNumber() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    final tail = List.generate(6, (_) => chars[r.nextInt(chars.length)]).join();
    return 'EDU-${DateTime.now().year}-$tail';
  }
}


/// One entry per course: the Arabic and English certificates of the same
/// course are a single certificate with a language choice.
List<List<Certificate>> groupCertsByCourse(List<Certificate> all) {
  final map = <String, List<Certificate>>{};
  for (final c in all) {
    map.putIfAbsent(c.examId != null ? 'e:${c.examId}' : c.courseId, () => []).add(c);
  }
  return map.values.toList();
}

/// Picks the variant matching [lang], else the first one.
Certificate pickCertLang(List<Certificate> g, String lang) =>
    g.firstWhere((c) => c.lang == lang, orElse: () => g.first);
