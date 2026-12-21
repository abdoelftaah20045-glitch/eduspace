import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/tenant.dart';

/// Server-side import jobs (part45_import_jobs.sql). The database does the
/// work, so it keeps going with the app closed.
class ServerImport {
  ServerImport._();

  static SupabaseClient get _c => Supabase.instance.client;

  /// Saves a job. Returns its id, or null when the server part is not
  /// installed yet (the caller then falls back to the old in-app import).
  static Future<String?> enqueue({
    required String kind,
    required String title,
    required List<Map<String, dynamic>> items,
    Map<String, dynamic> params = const {},
  }) async {
    try {
      final row = await _c
          .from('import_jobs')
          .insert({
            'tenant_id': TenantContext.id,
            'kind': kind,
            'title': title,
            'items': items,
            'params': params,
            'total': items.length,
          })
          .select('id')
          .single();
      unawaited(kick());
      return row['id'] as String;
    } catch (_) {
      return null;
    }
  }

  /// Runs batches right away while work remains (the cron does the rest).
  /// The loop stops unless the server answers with a positive count: a function
  /// that returns void or null would otherwise be called forty times on every
  /// poll, and the imports screen polls every five seconds.
  static Future<void> kick() async {
    try {
      for (var i = 0; i < 40; i++) {
        final n = await _c.rpc('kick_import_jobs');
        if (n is! int || n <= 0) break;
      }
    } catch (_) {}
  }

  static Future<List<Map<String, dynamic>>> list() async {
    // Filtered by this organization on purpose. The row carries tenant_id (the
    // insert above writes it), and until the table's own policy is confirmed the
    // only thing keeping one organization's import jobs out of another's screen
    // was that nobody asked for them.
    final rows = await _c
        .from('import_jobs')
        .select('id,kind,title,status,total,done,failed,cursor,last_error,created_at')
        .eq('tenant_id', TenantContext.id)
        .order('created_at', ascending: false)
        .limit(30);
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<void> stop(String id) async {
    await _c.rpc('stop_import_job', params: {'p_id': id});
  }

  static Future<void> start(String id) async {
    await _c.rpc('start_import_job', params: {'p_id': id});
    unawaited(kick());
  }
}


/// Server-side course-list (playlist) import (part49 + function playlist-import).
class ServerPlaylist {
  ServerPlaylist._();
  static SupabaseClient get _c => Supabase.instance.client;

  /// Saves the job on the server. Returns its id, or null when the server
  /// part is not installed yet (the caller keeps the old in-app import).
  static Future<String?> enqueue({
    required String title,
    required bool withDesc,
    required List<Map<String, dynamic>> items,
  }) async {
    try {
      final res = await _c.functions.invoke('playlist-import', body: {
        'action': 'create',
        'tenant_id': TenantContext.id,
        'title': title,
        'with_desc': withDesc,
        'items': items,
      }).timeout(const Duration(seconds: 60));
      final d = res.data;
      if (d is Map && d['ok'] == true) return '${d['job_id']}';
    } catch (_) {}
    return null;
  }

  /// Playlist details (title, channel, video count) for the review step.
  /// Null when the function has no preview action yet.
  static Future<List<Map<String, dynamic>>?> preview(List<String> urls) async {
    try {
      final res = await _c.functions
          .invoke('playlist-import', body: {'action': 'preview', 'urls': urls})
          .timeout(const Duration(seconds: 60));
      final d = res.data;
      if (d is Map && d['ok'] == true && d['items'] is List) {
        return [
          for (final i in d['items'] as List)
            if (i is Map) Map<String, dynamic>.from(i)
        ];
      }
    } catch (_) {}
    return null;
  }

  static Future<List<Map<String, dynamic>>> list() async {
    final rows = await _c
        .from('playlist_jobs')
        .select('id,title,status,total,done,failed,stop,last_error,items,created_at')
        .order('created_at', ascending: false)
        .limit(10);
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<void> stop(String id) async {
    // Read back: an update a row rule filters out matches nothing and still
    // reports success, so the screen used to keep showing the job as running
    // with no word about why the stop did not take.
    final done = await _c
        .from('playlist_jobs')
        .update({'stop': true, 'status': 'stopped'})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('job not stopped');
  }

  /// Continue / retry: failed lists go back to waiting.
  static Future<void> resume(String id) async {
    final row =
        await _c.from('playlist_jobs').select('items').eq('id', id).single();
    final items = [
      for (final i in (row['items'] as List? ?? const []))
        if (i is Map)
          {
            ...Map<String, dynamic>.from(i),
            if (i['state'] == 'err') ...{'state': 'wait', 'tries': 0, 'note': ''},
          }
    ];
    final done = await _c.from('playlist_jobs').update({
      'items': items,
      'stop': false,
      'status': 'queued',
      'paused_until': null,
      'busy_until': null,
    }).eq('id', id).select('id');
    if ((done as List).isEmpty) throw Exception('job not resumed');
  }

  /// Courses this job created (state ok), split into removable and "has students".
  static Future<Map<String, List<String>>> undoPlan(Map<String, dynamic> job) async {
    final ids = <String>{};
    for (final i in (job['items'] as List? ?? const [])) {
      if (i is Map && i['state'] == 'ok' && '${i['course_id'] ?? ''}'.isNotEmpty) {
        ids.add('${i['course_id']}');
      }
    }
    final all = ids.toList();
    final enrolled = <String>{};
    for (var k = 0; k < all.length; k += 80) {
      final part = all.sublist(k, k + 80 > all.length ? all.length : k + 80);
      final rows = await _c.from('enrollments').select('course_id').inFilter('course_id', part);
      for (final r in rows) {
        enrolled.add('${r['course_id']}');
      }
    }
    return {
      'remove': [for (final x in all) if (!enrolled.contains(x)) x],
      'skipped': enrolled.toList(),
    };
  }

  /// Removes the listed courses (their lessons go with them) and returns how
  /// many the server actually deleted.
  ///
  /// A refused delete matches no rows and still reports success, so without the
  /// read-back the screen told the admin a job's courses were gone while they
  /// were all still listed.
  static Future<int> undo(List<String> ids) async {
    var removed = 0;
    for (var k = 0; k < ids.length; k += 40) {
      final part = ids.sublist(k, k + 40 > ids.length ? ids.length : k + 40);
      final done =
          await _c.from('courses').delete().inFilter('id', part).select('id');
      removed += (done as List).length;
    }
    return removed;
  }
}
