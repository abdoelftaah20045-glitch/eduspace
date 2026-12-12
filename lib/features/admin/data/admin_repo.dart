import 'dart:io';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/chunked_upload.dart';
import '../../../core/img_compress.dart';
import '../../courses/data/courses_repo.dart';

import '../../../core/tenant.dart';

/// Admin-side data access. The server enforces admin rights with RLS
/// (is_admin()); these calls only succeed for admin/super_admin users.
class AdminRepository {
  AdminRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  static String get _uid => _c.auth.currentUser!.id;

  /// Client-side check used to show or hide admin entry points.
  static bool? _adminV;
  static String? _adminK;
  static DateTime _adminAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<bool>? _adminBusy;
  static List<String>? _scopesV;
  static String? _scopesK;
  static DateTime _scopesAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<String>>? _scopesBusy;

  static String get _ck => '${_c.auth.currentUser?.id}|${TenantContext.id}';

  /// Drop the remembered role answers (after roles change).
  static void forgetRoles() {
    _adminV = null;
    _scopesV = null;
  }

  /// Asked by many screens at open: one request, remembered 10 minutes.
  static Future<bool> isAdmin() {
    if (_c.auth.currentUser == null) return Future.value(false);
    if (_adminV != null &&
        _adminK == _ck &&
        DateTime.now().difference(_adminAt).inSeconds < (_adminV! ? 600 : 30)) {
      return Future.value(_adminV!);
    }
    if (_adminBusy != null) return _adminBusy!;
    final k = _ck;
    final f = _isAdminRaw().then((v) {
      _adminV = v;
      _adminK = k;
      _adminAt = DateTime.now();
      return v;
    });
    _adminBusy = f;
    f.whenComplete(() {
      if (identical(_adminBusy, f)) _adminBusy = null;
    });
    return f;
  }

  static Future<bool> _isAdminRaw() async {
    try {
      final rows = await _c
          .from('user_roles')
          .select('roles(name,tenant_id)')
          .eq('user_id', _uid);
      return holdsAdminRole(rows, TenantContext.id);
    } catch (_) {
      return false;
    }
  }

  /// True when one of these user_roles rows carries an admin role for the
  /// organization on screen, or a global one (tenant_id null, the rows that
  /// predate per-organization roles).
  ///
  /// An admin role belonging to a DIFFERENT organization does not count. The
  /// database answers that question with is_tenant_admin(), which refuses that
  /// person, so offering the panel here only leads to screens where every write
  /// is refused. Being an admin somewhere is not being an admin here.
  static bool holdsAdminRole(List<dynamic> rows, String? tenantId) {
    for (final row in rows) {
      if (row is! Map) continue;
      final role = row['roles'];
      if (role is! Map) continue;
      final name = role['name'] as String?;
      if (name != 'admin' && name != 'super_admin') continue;
      final rid = role['tenant_id'] as String?;
      if (rid == null || rid == tenantId) return true;
    }
    return false;
  }

  /// True for the platform owner only (0093). Coupons, plans and invoices are
  /// his, so an organization's admin must not be offered them. The check fails
  /// closed: when the server cannot answer, nobody is treated as the owner.
  static bool? _ownerV;
  static DateTime? _ownerAt;

  static Future<bool> isPlatformOwner() async {
    if (_c.auth.currentUser == null) return false;
    if (_ownerV != null &&
        DateTime.now().difference(_ownerAt!).inMinutes < 10) {
      return _ownerV!;
    }
    try {
      final r = await _c.rpc('is_platform_owner');
      _ownerV = r == true;
    } catch (_) {
      // Hiding the owner tab on a database without the function is harmless;
      // showing coupons, plans and invoices to every organization admin is not.
      _ownerV = false;
    }
    _ownerAt = DateTime.now();
    return _ownerV!;
  }

  /// Staff scopes (courses, exams, support, ...) from the my_scopes RPC.
  /// Empty when SQL part 11 is not installed or the user has no staff role.
  static Future<List<String>> myScopes() {
    if (_c.auth.currentUser == null) return Future.value(const []);
    if (_scopesV != null &&
        _scopesK == _ck &&
        DateTime.now().difference(_scopesAt).inSeconds < (_scopesV!.isNotEmpty ? 600 : 30)) {
      return Future.value(_scopesV!);
    }
    if (_scopesBusy != null) return _scopesBusy!;
    final k = _ck;
    final f = _myScopesRaw().then((v) {
      _scopesV = v;
      _scopesK = k;
      _scopesAt = DateTime.now();
      return v;
    });
    _scopesBusy = f;
    f.whenComplete(() {
      if (identical(_scopesBusy, f)) _scopesBusy = null;
    });
    return f;
  }

  static Future<List<String>> _myScopesRaw() async {
    try {
      final r = await _c.rpc('my_scopes', params: {'t': TenantContext.id});
      return (r as List).map((e) => e.toString()).toList();
    } catch (_) {
      return const [];
    }
  }

  /// True for admins and for staff that hold at least one scope.
  static Future<bool> hasAdminAccess() async {
    if (await isAdmin()) return true;
    return (await myScopes()).isNotEmpty;
  }

  /// Every course regardless of status, newest first.
  /// Light list (id + title) for pickers: no descriptions, so thousands of
  /// imported courses still load fast.
  static Future<List<Map<String, dynamic>>> fetchCourseOptions() async {
    final out = <Map<String, dynamic>>[];
    const page = 1000;
    for (var from = 0; from < 20000; from += page) {
      final rows = await _c
          .from('courses')
          .select('id,title')
          .eq('tenant_id', TenantContext.id)
          .order('title')
          .order('id')
          .range(from, from + page - 1);
      out.addAll(List<Map<String, dynamic>>.from(rows));
      if (rows.length < page) break;
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> fetchAllCourses() async {
    // Page through every course (the old fixed limit hid everything past the newest 100).
    final out = <Map<String, dynamic>>[];
    const page = 500;
    for (var from = 0; from < 10000; from += page) {
      final rows = await _c
          .from('courses')
          .select()
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .order('id')
          .range(from, from + page - 1);
      out.addAll(List<Map<String, dynamic>>.from(rows));
      if (rows.length < page) break;
    }
    return out;
  }

  /// Upload an assignment attachment to the private course-media bucket;
  /// returns a `storage://` reference for assignments.attachment_url.
  static Future<String> uploadAssignmentAttachment({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final path =
        '${TenantContext.id}/assignments/${DateTime.now().millisecondsSinceEpoch}_$safe';
    await _c.storage.from('course-media').uploadBinary(path, bytes);
    return 'storage://course-media/$path';
  }

  /// Upload a lesson media file (video, pdf, audio, ...) to the private
  /// course-media bucket; returns a `storage://` reference for
  /// lessons.media_url that the player resolves to a signed URL.
  static Future<String> uploadLessonMedia({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final path =
        '${TenantContext.id}/lessons/${DateTime.now().millisecondsSinceEpoch}_$safe';
    await _c.storage.from('course-media').uploadBinary(path, bytes);
    return 'storage://course-media/$path';
  }

  /// A resumable upload for lesson media, built but not started: the screen
  /// drives it so it can show real progress, cancel, and resume after a drop.
  /// Same path shape as [uploadLessonMedia], so media_url stays the same kind
  /// of `storage://` reference.
  static ChunkedUpload lessonMediaUpload({
    required String fileName,
    required File file,
    void Function(UploadProgress progress)? onProgress,
  }) {
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final path =
        '${TenantContext.id}/lessons/${DateTime.now().millisecondsSinceEpoch}_$safe';
    return ChunkedUpload(
      bucket: 'course-media',
      path: path,
      file: file,
      contentType: ChunkedUpload.mimeFor(fileName),
      onProgress: onProgress,
    );
  }

  /// Upload a course cover image to the public `covers` bucket and
  /// return its public URL, ready to store in courses.cover_url.
  static Future<String> uploadCourseCover({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    var path =
        '${TenantContext.id}/${DateTime.now().millisecondsSinceEpoch}_$safe';
    final pack = await ImgCompress.pack(bytes);
    if (pack == null) {
      await _c.storage.from('covers').uploadBinary(path, bytes);
      return _c.storage.from('covers').getPublicUrl(path);
    }
    if (pack.ext.isNotEmpty && !path.toLowerCase().endsWith(pack.ext)) {
      path = '$path${pack.ext}';
    }
    await _c.storage.from('covers').uploadBinary(path, pack.full);
    try {
      await _c.storage
          .from('covers')
          .uploadBinary('$path.t.jpg', pack.thumb);
    } catch (_) {}
    return _c.storage.from('covers').getPublicUrl(path);
  }

  static Future<String> createCourse(Map<String, dynamic> values) async {
    CoursesRepository.invalidateList();
    final row = await _c
        .from('courses')
        .insert({...values, 'created_by': _uid, 'tenant_id': TenantContext.id})
        .select('id')
        .single();
    return row['id'] as String;
  }

  static Future<void> updateCourse(String id, Map<String, dynamic> values) async {
    CoursesRepository.invalidateList();
    // Ask for the row back: an update the row rules filtered out changes
    // nothing, and reporting "saved" for that is worse than an error.
    final rows = await _c.from('courses').update({
      ...values,
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', id).select('id');
    if (rows.isEmpty) {
      throw Exception('course not updated (no permission or missing)');
    }
  }

  static Future<void> deleteCourse(String id) async {
    CoursesRepository.invalidateList();
    await _c.from('courses').delete().eq('id', id);
  }

  static Future<List<Map<String, dynamic>>> fetchSections(String courseId) async {
    return _c
        .from('course_sections')
        .select('*, lessons(*)')
        .eq('course_id', courseId)
        .order('sort_order');
  }

  static Future<void> addSection(String courseId, String title, int sortOrder) async {
    await _c.from('course_sections').insert({
      'course_id': courseId,
      'title': title,
      'sort_order': sortOrder,
    });
  }

  static Future<void> renameSection(String id, String title) async {
    final done = await _c
        .from('course_sections')
        .update({'title': title})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('section not renamed');
  }

  static Future<void> deleteSection(String id) async {
    final done =
        await _c.from('course_sections').delete().eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('section not deleted');
  }

  static Future<void> moveSection(String id, int newOrder) async {
    final done = await _c
        .from('course_sections')
        .update({'sort_order': newOrder})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('section not moved');
  }

  static Future<String> addLesson(Map<String, dynamic> values) async {
    final row = await _c.from('lessons').insert(values).select('id').single();
    return row['id'] as String;
  }

  static Future<void> updateLesson(String id, Map<String, dynamic> values) async {
    final rows = await _c.from('lessons').update({
      ...values,
      'updated_at': DateTime.now().toIso8601String(),
    }).eq('id', id).select('id');
    if (rows.isEmpty) {
      throw Exception('lesson not updated (no permission or missing)');
    }
  }

  /// Lesson ids among these that already have an exam, so the admin can see
  /// which videos still need one without opening each lesson.
  static Future<Set<String>> examLessonIds(List<String> lessonIds) async {
    if (lessonIds.isEmpty) return <String>{};
    try {
      final rows = await _c
          .from('exams')
          .select('lesson_id')
          .inFilter('lesson_id', lessonIds);
      return {
        for (final r in rows)
          if (r['lesson_id'] != null) '${r['lesson_id']}'
      };
    } catch (_) {
      // The list still works without the marker.
      return <String>{};
    }
  }

  static Future<void> deleteLesson(String id) async {
    // A delete that matches no row (already gone, or refused by a policy)
    // returns success, so the row is read back: the caller reports a deletion
    // that happened instead of one that did not.
    final done = await _c.from('lessons').delete().eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('lesson not deleted');
  }

  static Future<void> moveLesson(String id, int newOrder) async {
    final done = await _c
        .from('lessons')
        .update({'sort_order': newOrder})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('lesson not moved');
  }
}
