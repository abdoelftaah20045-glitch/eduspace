import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/search_norm.dart';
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
  String _query = '';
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${S.of(context).t('generic_error')}: $e')));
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
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.of(context).t('cancel'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.of(context).t('delete'))),
          ],
        ),
      ) ??
      false;

  Future<void> _delete(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return;
    if (!await _confirm(S.of(context).t('bv_delete_n').replaceAll('{n}', '${items.length}'))) return;
    try {
      // Only drop the rows the server actually deleted: a filtered delete
      // answers success, and the lesson would disappear from this list while it
      // is still in the course.
      final done = await _c
          .from('lessons')
          .delete()
          .inFilter('id', [for (final l in items) l['id']])
          .select('id');
      final gone = {for (final r in done as List) '${(r as Map)['id']}'};
      if (gone.isEmpty) throw Exception('lessons not deleted');
      setState(() => _bad.removeWhere((b) => gone.contains('${b['id']}')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${S.of(context).t('generic_error')}: $e')));
      }
    }
  }

  /// One button: inside each course, keep one lesson per identical video and
  /// delete the other copies. Copies with student progress are never deleted.
  Future<void> _dedupe() async {
    try {
      final all = <Map<String, dynamic>>[];
      for (var from = 0; from < 60000; from += 1000) {
        final rows = await _c
            .from('lessons')
            .select('id,course_id,media_url,sort_order,created_at')
            .not('media_url', 'is', null)
            .order('id')
            .range(from, from + 999);
        all.addAll(List<Map<String, dynamic>>.from(rows as List));
        if (rows.length < 1000) break;
      }
      final groups = <String, List<Map<String, dynamic>>>{};
      for (final l in all) {
        final u = '${l['media_url'] ?? ''}'.trim();
        if (u.isEmpty) continue;
        final y = _ytId(u) ?? u;
        groups.putIfAbsent('${l['course_id']}|$y', () => []).add(l);
      }
      groups.removeWhere((k, v) => v.length < 2);
      final ids = [for (final g in groups.values) for (final l in g) '${l['id']}'];
      final withProg = <String>{};
      for (var k = 0; k < ids.length; k += 80) {
        final part = ids.sublist(k, k + 80 > ids.length ? ids.length : k + 80);
        final rows = await _c.from('lesson_progress').select('lesson_id').inFilter('lesson_id', part);
        for (final r in rows) {
          withProg.add('${r['lesson_id']}');
        }
      }
      final del = <String>[];
      var skipped = 0;
      for (final g in groups.values) {
        g.sort((a, b) {
          final pa = withProg.contains('${a['id']}') ? 0 : 1;
          final pb = withProg.contains('${b['id']}') ? 0 : 1;
          if (pa != pb) return pa.compareTo(pb);
          final sa = (a['sort_order'] as num?) ?? 0;
          final sb = (b['sort_order'] as num?) ?? 0;
          if (sa != sb) return sa.compareTo(sb);
          return '${a['created_at']}'.compareTo('${b['created_at']}');
        });
        for (final l in g.skip(1)) {
          if (withProg.contains('${l['id']}')) {
            skipped++;
          } else {
            del.add('${l['id']}');
          }
        }
      }
      if (!mounted) return;
      if (groups.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(S.of(context).t('bv_none_dup'))));
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(S.of(context).t('bv_dup_title')),
          content: Text(S.of(context).t('bv_dup_body')
              .replaceAll('{g}', '${groups.length}')
              .replaceAll('{d}', '${del.length}')
              .replaceAll('{s}', '$skipped')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.of(context).t('bv_no'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.of(context).t('bv_dup_do'))),
          ],
        ),
      );
      if (ok != true) return;
      var removed = 0;
      for (var k = 0; k < del.length; k += 40) {
        final part = del.sublist(k, k + 40 > del.length ? del.length : k + 40);
        final done =
            await _c.from('lessons').delete().inFilter('id', part).select('id');
        removed += (done as List).length;
      }
      if (removed == 0) throw Exception('duplicates not deleted');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(S.of(context).t('bv_dup_done')
                .replaceAll('{d}', '$removed')
                .replaceAll('{g}', '${groups.length}')
                .replaceAll('{s}', '$skipped'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${S.of(context).t('generic_error')}: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final embed = _bad.where((b) => b['_st'] == 'embed').toList();
    final gone = _bad.where((b) => b['_st'] == 'gone').toList();
    final shown = _query.isEmpty
        ? _bad
        : [for (final b in _bad) if (matchesAny(_query, b)) b];
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).t('bv_title'))),
      body: ListView(padding: const EdgeInsets.all(8), children: [
        FilledButton.tonal(onPressed: _dedupe, child: Text(S.of(context).t('bv_dedupe_all'))),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(S.of(context).t('bv_daily'),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(_run == null
                  ? S.of(context).t('bv_never')
                  : '${S.of(context).t('bv_last_run').replaceAll('{t}', '${_run!['started_at']}'.replaceFirst('T', ' ').split('.').first)}'
                      '${_run!['finished_at'] == null ? S.of(context).t('bv_running') : ''}\n'
                      '${S.of(context).t('bv_counts').replaceAll('{c}', '${_run!['checked']}').replaceAll('{h}', '${_run!['hidden']}').replaceAll('{r}', '${_run!['restored']}').replaceAll('{e}', '${_run!['embed_blocked']}')}'),
              if (_run == null || DateTime.tryParse('${_run!['started_at']}') == null || DateTime.now().difference(DateTime.parse('${_run!['started_at']}')).inHours >= 25)
                Text(S.of(context).t('bv_stale'),
                    style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
              if (_kicked) Text(S.of(context).t('bv_kicked')),
              Row(children: [
                TextButton(onPressed: _runNow, child: Text(S.of(context).t('bv_run_now'))),
                TextButton(onPressed: _loadRun, child: Text(S.of(context).t('bv_refresh'))),
              ]),
            ]),
          ),
        ),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _running ? () => setState(() => _stop = true) : _scan,
              child: Text(_running ? S.of(context).t('bv_stop') : S.of(context).t('bv_scan')),
            ),
          ),
          const SizedBox(width: 8),
          if (gone.isNotEmpty)
            Expanded(
              child: OutlinedButton(
                onPressed: () => _delete(gone),
                child: Text(S.of(context).t('bv_del_gone').replaceAll('{n}', '${gone.length}')),
              ),
            ),
        ]),
        if (embed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(S.of(context).t('bv_embed_note').replaceAll('{n}', '${embed.length}')),
          ),
        if (_total > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
              const SizedBox(height: 4),
              Text(S.of(context).t('bv_progress').replaceAll('{d}', '$_done').replaceAll('{t}', '$_total').replaceAll('{b}', '${_bad.length}')),
            ]),
          ),
        if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
        if (_bad.isNotEmpty)
          TextField(
            decoration: InputDecoration(
                hintText: S.of(context).t('search_hint'),
                prefixIcon: const Icon(Icons.search)),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
        if (_query.isNotEmpty && shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(S.of(context).t('search_none')),
          ),
        for (final b in shown)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${b['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(b['_st'] == 'embed' ? S.of(context).t('bv_st_embed') : S.of(context).t('bv_st_gone')),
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
