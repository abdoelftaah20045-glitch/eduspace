import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Admin: checks every YouTube lesson with YouTube's public oEmbed endpoint
/// (no key). 401 = the owner disabled embedding, 403/404 = private/removed.
/// Embed-blocked lessons are only counted (they play in the fallback player); only private/removed ones can be deleted, with confirm.
class AdminBlockedVideosScreen extends StatefulWidget {
  const AdminBlockedVideosScreen({super.key});

  @override
  State<AdminBlockedVideosScreen> createState() => _AdminBlockedVideosScreenState();
}

class _AdminBlockedVideosScreenState extends State<AdminBlockedVideosScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  bool _running = false;
  bool _stop = false;
  int _done = 0;
  int _total = 0;
  String? _error;
  final List<Map<String, dynamic>> _bad = [];
  Map<String, dynamic>? _run;
  bool _kicked = false;

  @override
  void initState() {
    super.initState();
    _loadRun();
  }

  Future<void> _loadRun() async {
    try {
      final r = await _c
          .from('video_health_runs')
          .select()
          .order('started_at', ascending: false)
          .limit(1);
      final l = List<Map<String, dynamic>>.from(r as List);
      if (mounted) setState(() => _run = l.isEmpty ? null : l.first);
    } catch (_) {}
  }

  Future<void> _runNow() async {
    try {
      await _c.rpc('video_health_run_now');
      if (mounted) setState(() => _kicked = true);
      await Future<void>.delayed(const Duration(seconds: 8));
      await _loadRun();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر التشغيل: $e')));
      }
    }
  }

  static String? _ytId(String url) {
    final m = RegExp(r'(?:youtu\.be/|v=|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})')
        .firstMatch(url);
    return m?.group(1);
  }

  Future<String> _check(String id) async {
    for (var i = 0; i < 2; i++) {
      try {
        final r = await http
            .get(Uri.parse(
                'https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=$id&format=json'))
            .timeout(const Duration(seconds: 12));
        if (r.statusCode == 200) return 'ok';
        if (r.statusCode == 401) return 'embed';
        if (r.statusCode == 403 || r.statusCode == 404) return 'gone';
        if (r.statusCode == 429) await Future<void>.delayed(const Duration(seconds: 3));
      } catch (_) {}
    }
    return 'ok';
  }

  Future<void> _scan() async {
    setState(() {
      _running = true;
      _stop = false;
      _error = null;
      _done = 0;
      _total = 0;
      _bad.clear();
    });
    try {
      final lessons = <Map<String, dynamic>>[];
      for (var from = 0; from < 50000; from += 1000) {
        final rows = await _c
            .from('lessons')
            .select('id,course_id,title,media_url')
            .order('id')
            .range(from, from + 999);
        lessons.addAll(List<Map<String, dynamic>>.from(rows as List));
        if (rows.length < 1000) break;
      }
      final byVid = <String, List<Map<String, dynamic>>>{};
      for (final l in lessons) {
        final id = _ytId('${l['media_url'] ?? ''}');
        if (id != null) (byVid[id] ??= []).add(l);
      }
      final ids = byVid.keys.toList();
      if (mounted) setState(() => _total = ids.length);
      var next = 0;
      Future<void> worker() async {
        while (!_stop && mounted) {
          if (next >= ids.length) return;
          final id = ids[next++];
          final st = await _check(id);
          if (st != 'ok') {
            for (final l in byVid[id]!) {
              _bad.add({...l, '_st': st});
            }
          }
          if (mounted) setState(() => _done++);
        }
      }

      await Future.wait([for (var i = 0; i < 6; i++) worker()]);
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _running = false);
  }

  Future<bool> _confirm(String msg) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Text(msg),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
          ],
        ),
      ) ??
      false;

  Future<void> _delete(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return;
    if (!await _confirm('حذف ${items.length} درس؟')) return;
    try {
      await _c.from('lessons').delete().inFilter('id', [for (final l in items) l['id']]);
      setState(() => _bad.removeWhere((b) => items.any((l) => l['id'] == b['id'])));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحذف: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final embed = _bad.where((b) => b['_st'] == 'embed').toList();
    final gone = _bad.where((b) => b['_st'] == 'gone').toList();
    return Scaffold(
      appBar: AppBar(title: const Text('فحص الفيديوهات الممنوعة')),
      body: ListView(padding: const EdgeInsets.all(8), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('الفحص التلقائي اليومي (على السيرفر)',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(_run == null
                  ? 'لسه ما اشتغلش.'
                  : 'آخر تشغيل: ${'${_run!['started_at']}'.replaceFirst('T', ' ').split('.').first}'
                      '${_run!['finished_at'] == null ? ' (شغّال...)' : ''}\n'
                      'تم فحص ${_run!['checked']} · اتخفى ${_run!['hidden']} · رجع ${_run!['restored']} · تضمين ممنوع ${_run!['embed_blocked']}'),
              if (_run == null || DateTime.tryParse('${_run!['started_at']}') == null || DateTime.now().difference(DateTime.parse('${_run!['started_at']}')).inHours >= 25)
                const Text('تنبيه: مفيش تشغيل تلقائي خلال آخر 25 ساعة. الفحص اليومي على السيرفر مش شغال، راجع إعداد الجدولة.',
                    style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
              if (_kicked) const Text('اتبعت أمر التشغيل، حدّث بعد دقيقة.'),
              Row(children: [
                TextButton(onPressed: _runNow, child: const Text('شغّل الآن')),
                TextButton(onPressed: _loadRun, child: const Text('تحديث')),
              ]),
            ]),
          ),
        ),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _running ? () => setState(() => _stop = true) : _scan,
              child: Text(_running ? 'إيقاف' : 'ابدأ الفحص'),
            ),
          ),
          const SizedBox(width: 8),
          if (gone.isNotEmpty)
            Expanded(
              child: OutlinedButton(
                onPressed: () => _delete(gone),
                child: Text('حذف الخاص/المحذوف (${gone.length})'),
              ),
            ),
        ]),
        if (embed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${embed.length} درس تضمينه ممنوع: بتشتغل في المشغّل البديل داخل التطبيق (للعلم فقط، بدون حذف).'),
          ),
        if (_total > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
              const SizedBox(height: 4),
              Text('تم فحص $_done من $_total فيديو · مشاكل: ${_bad.length}'),
            ]),
          ),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
        for (final b in _bad)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${b['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(b['_st'] == 'embed' ? 'التضمين ممنوع' : 'خاص أو محذوف'),
            trailing: b['_st'] == 'gone'
                ? IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    onPressed: () => _delete([b]),
                  )
                : null,
          ),
      ]),
    );
  }
}
