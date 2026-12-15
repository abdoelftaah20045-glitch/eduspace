import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/disk_cache.dart';
import '../../../core/tenant.dart';
import '../auto_category.dart';

/// Admin tools: audit log, categories, organization settings, report numbers.
/// RLS is the real gate; every query is also scoped to the current tenant.
class AdminToolsRepository {
  AdminToolsRepository._();

  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static SupabaseClient get _c => Supabase.instance.client;

  // ---------- audit log (A33) ----------

  /// Best effort: a failed audit write must never block the admin action.
  static Future<void> log(String action,
      {String? entity, String? entityId, Map<String, dynamic>? details}) async {
    try {
      await _c.from('audit_log').insert({
        'tenant_id': TenantContext.id,
        'actor_id': _c.auth.currentUser?.id,
        'action': action,
        'entity': entity,
        'entity_id': entityId,
        'details': details ?? <String, dynamic>{},
      });
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> fetchAudit({int limit = 100}) {
    return _c
        .from('audit_log')
        .select('*, profiles(full_name, email)')
        .eq('tenant_id', TenantContext.id)
        .order('created_at', ascending: false)
        .limit(limit);
  }

  // ---------- categories / levels / tags (A11) ----------

  static Future<List<Map<String, dynamic>>> fetchCategories() {
    return _c
        .from('categories')
        .select()
        .eq('tenant_id', TenantContext.id)
        .order('kind')
        .order('sort_order')
        .order('name');
  }

  /// Makes sure a category exists (and its main subject).
  static Future<void> ensureCategory(String name, {String? parent}) async {
    final have = <String>{
      for (final c in await fetchCategories())
        if (c['kind'] == 'category') (c['name'] as String).trim().toLowerCase()
    };
    if (parent != null && !have.contains(parent.toLowerCase())) {
      await addCategory('category', parent);
    }
    if (!have.contains(name.toLowerCase())) {
      await addCategory('category', name);
    }
  }

  /// Sets the category of one course (creating the category if needed).
  static Future<void> setCourseField(String courseId, String name) async {
    await ensureCategory(name, parent: AutoCategory.parentOf(name));
    final done =
        await _c.from('courses').update({'field': name}).eq('id', courseId).select('id');
    if ((done as List).isEmpty) throw Exception('course category not set');
  }

  /// Sorts every course that has no category, only when the content clearly
  /// belongs to a real subject. Returns (sorted, needs review).
  static Future<(int, int)> autoClassifyCourses() async {
    final cats = <String>[
      for (final c in await fetchCategories())
        if (c['kind'] == 'category') (c['name'] as String).trim()
    ];
    final rows = await _c
        .from('courses')
        .select('id, title, description, field, instructor_name')
        .eq('tenant_id', TenantContext.id)
        .limit(2000);
    var n = 0;
    var left = 0;
    for (final r in rows as List) {
      final m = r as Map;
      if ('${m['field'] ?? ''}'.trim().isNotEmpty) continue;
      final pk = AutoCategory.pick(
        title: '${m['title'] ?? ''}',
        description: '${m['description'] ?? ''}',
        existing: cats,
        channel: '${m['instructor_name'] ?? ''}',
      );
      if (pk == null) {
        left++;
        continue;
      }
      try {
        await ensureCategory(pk.name, parent: pk.parent);
        cats.add(pk.name);
      } catch (_) {}
      // Count only the rows the server changed: the screen reports this number
      // as "sorted", and a refused update would inflate it.
      try {
        final done = await _c
            .from('courses')
            .update({'field': pk.name})
            .eq('id', m['id'])
            .select('id');
        if ((done as List).isNotEmpty) n++;
      } catch (_) {}
    }
    return (n, left);
  }

  static Future<void> addCategory(String kind, String name) async {
    final row = await _c
        .from('categories')
        .insert({
          'tenant_id': TenantContext.id,
          'kind': kind,
          'name': name.trim(),
        })
        .select('id')
        .single();
    await log('category.create',
        entity: 'category',
        entityId: row['id'] as String,
        details: {'kind': kind, 'name': name.trim()});
  }

  static Future<void> renameCategory(String id, String name) async {
    final done = await _c
        .from('categories')
        .update({'name': name.trim()})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('category not renamed');
    await log('category.rename',
        entity: 'category', entityId: id, details: {'name': name.trim()});
  }

  static Future<void> deleteCategory(String id) async {
    final done = await _c.from('categories').delete().eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('category not deleted');
    await log('category.delete', entity: 'category', entityId: id);
  }

  // ---------- organization settings (A32) ----------

  static Future<Map<String, dynamic>> fetchSettings() async {
    final rows = await _c
        .from('tenant_settings')
        .select('setting_key, setting_value')
        .eq('tenant_id', TenantContext.id);
    return {
      for (final r in rows)
        r['setting_key'] as String: r['setting_value'],
    };
  }

  static Future<void> saveSetting(String key, Map<String, dynamic> value) async {
    try {
      await _c.from('tenant_settings').upsert({
        'tenant_id': TenantContext.id,
        'setting_key': key,
        'setting_value': value,
        'updated_by': _c.auth.currentUser?.id,
        'updated_at': DateTime.now().toIso8601String(),
      }, onConflict: 'tenant_id,setting_key');
      // Read back: a silently filtered write (policy) must not look saved.
      final back = await _c
          .from('tenant_settings')
          .select('updated_at')
          .eq('tenant_id', TenantContext.id)
          .eq('setting_key', key)
          .maybeSingle();
      if (back == null) throw Exception('not saved (no row after write)');
    } catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '');
      messengerKey.currentState?.showSnackBar(SnackBar(
        backgroundColor: Colors.red.shade700,
        duration: const Duration(seconds: 8),
        content: Text('Save failed [$key]: $msg'),
      ));
      rethrow;
    }
    await log('settings.update', entity: 'settings', entityId: key);
  }

  // ---------- reports (A30) ----------

  /// (rows, ok). A missing column or a refused read must not blank the whole
  /// report, but it must not turn into a row of zeros that looks real either.
  static Future<(List<Map<String, dynamic>>, bool)> _rows(
      String table, String cols) async {
    try {
      final r = await _c
          .from(table)
          .select(cols)
          .eq('tenant_id', TenantContext.id)
          .limit(5000);
      return (List<Map<String, dynamic>>.from(r), true);
    } catch (_) {
      return (<Map<String, dynamic>>[], false);
    }
  }

  /// All report numbers in one call. Counts are over the current tenant only.
  static Future<Map<String, dynamic>> fetchReport() async {
    List<Map<String, dynamic>> members;
    var partial = false;
    try {
      members = List<Map<String, dynamic>>.from(await _c
          .from('profiles')
          .select('id, status, created_at, tenant_memberships!user_id!inner(tenant_id)')
          .eq('tenant_memberships.tenant_id', TenantContext.id)
          .limit(5000));
    } catch (_) {
      members = <Map<String, dynamic>>[];
      partial = true;
    }
    final results = await Future.wait([
      _rows('courses', 'id, status'),
      _rows('enrollments', 'id, status, course_id'),
      _rows('exam_attempts', 'id, status, passed, score, max_score'),
      _rows('certificates', 'id, status'),
    ]);
    for (final r in results) {
      if (!r.$2) partial = true;
    }
    final courses = results[0].$1;
    final enrollments = results[1].$1;
    final attempts =
        results[2].$1.where((a) => a['status'] != 'in_progress').toList();
    final certs = results[3].$1;

    int cnt(List<Map<String, dynamic>> l, bool Function(Map<String, dynamic>) f) =>
        l.where(f).length;
    final since = DateTime.now().subtract(const Duration(days: 30));
    final newStudents = members.where((m) {
      final d = DateTime.tryParse((m['created_at'] as String?) ?? '');
      return d != null && d.isAfter(since);
    }).length;
    var pctSum = 0.0, pctN = 0;
    for (final a in attempts) {
      final sc = (a['score'] as num?)?.toDouble();
      final mx = (a['max_score'] as num?)?.toDouble();
      if (sc != null && mx != null && mx > 0) {
        pctSum += sc / mx * 100;
        pctN++;
      }
    }
    final passed = cnt(attempts, (a) => a['passed'] == true);
    final completed = cnt(enrollments, (e) => e['status'] == 'completed');
    return {
      // True when a read was refused or failed: the screen says so instead of
      // showing the missing part as a real zero.
      'partial': partial,
      'students_total': members.length,
      'students_active': cnt(members, (m) => m['status'] == 'active'),
      'students_pending': cnt(members, (m) => m['status'] == 'pending'),
      'students_suspended': cnt(members, (m) => m['status'] == 'suspended'),
      'students_new_30d': newStudents,
      'courses_total': courses.length,
      'courses_published': cnt(courses, (c) => c['status'] == 'published'),
      'enrollments_total': enrollments.length,
      'enrollments_completed': completed,
      'completion_rate': enrollments.isEmpty
          ? 0.0
          : completed / enrollments.length * 100,
      'exam_attempts': attempts.length,
      'exam_avg_percent': pctN == 0 ? 0.0 : pctSum / pctN,
      'exam_pass_rate':
          attempts.isEmpty ? 0.0 : passed / attempts.length * 100,
      'certificates_issued': cnt(certs, (c) => c['status'] != 'cancelled'),
      'certificates_cancelled': cnt(certs, (c) => c['status'] == 'cancelled'),
    };
  }

  // ---------- student detail (A03) ----------

  static Future<Map<String, dynamic>> fetchStudentDetail(String userId) async {
    final results = await Future.wait([
      _c
          .from('enrollments')
          .select('id, status, created_at, courses(title)')
          .eq('user_id', userId)
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false)
          .limit(50),
      _c
          .from('exam_attempts')
          .select('status, score, max_score, passed, submitted_at, exams(title)')
          .eq('user_id', userId)
          .eq('tenant_id', TenantContext.id)
          .neq('status', 'in_progress')
          .order('submitted_at', ascending: false)
          .limit(50),
    ]);
    DiskCache.save('student_$userId', [
      {
        'enrollments': [
          for (final m in results[0]) Map<String, dynamic>.from(m as Map),
        ],
      },
      {
        'attempts': [
          for (final m in results[1]) Map<String, dynamic>.from(m as Map),
        ],
      },
    ]);
    return {'enrollments': results[0], 'attempts': results[1]};
  }

  /// The device copy of one student's enrollments and attempts.
  static Future<Map<String, dynamic>> savedStudentDetail(
      String userId) async {
    final rows = await DiskCache.load('student_$userId');
    final enr = <Map<String, dynamic>>[];
    final att = <Map<String, dynamic>>[];
    for (final r in rows) {
      if (r['enrollments'] is List) {
        for (final m in r['enrollments'] as List) {
          if (m is Map) enr.add(Map<String, dynamic>.from(m));
        }
      }
      if (r['attempts'] is List) {
        for (final m in r['attempts'] as List) {
          if (m is Map) att.add(Map<String, dynamic>.from(m));
        }
      }
    }
    return {'enrollments': enr, 'attempts': att};
  }

  // ---------- course status (A07) ----------

  static Future<void> setCourseStatus(String id, String status,
      {bool notify = false}) async {
    final base = {
      'status': status,
      'updated_at': DateTime.now().toIso8601String(),
    };
    List done;
    if (notify && status == 'published') {
      try {
        done = await _c
            .from('courses')
            .update({...base, 'notify_on_publish': true})
            .eq('id', id)
            .select('id');
      } catch (_) {
        // Column not there yet (SQL part 29 not run): publish without notify.
        done = await _c.from('courses').update(base).eq('id', id).select('id');
      }
    } else {
      done = await _c.from('courses').update(base).eq('id', id).select('id');
    }
    if (done.isEmpty) throw Exception('course status not changed');
    await log('course.status',
        entity: 'course',
        entityId: id,
        details: {'status': status, if (notify) 'notify': true});
  }

  // ---------- targeted notifications (A26) ----------

  static Future<int> notifyAudience({
    required String title,
    required String body,
    String? courseId,
    String? userId,
    List<String> images = const [],
  }) async {
    if (images.isNotEmpty) {
      final n = await _c.rpc('admin_notify_audience_img', params: {
        'p_title': title,
        'p_body': body,
        'p_type': 'general',
        'p_tenant_id': TenantContext.id,
        'p_course_id': courseId,
        'p_user_id': userId,
        'p_data': {'images': images},
      });
      return (n as num?)?.toInt() ?? 0;
    }
    final n = await _c.rpc('admin_notify_audience', params: {
      'p_title': title,
      'p_body': body,
      'p_type': 'general',
      'p_tenant_id': TenantContext.id,
      'p_course_id': courseId,
      'p_user_id': userId,
    });
    return (n as num?)?.toInt() ?? 0;
  }
}
