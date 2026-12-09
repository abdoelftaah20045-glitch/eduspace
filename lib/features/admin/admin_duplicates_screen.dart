import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/search_norm.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/admin_repo.dart';
import 'data/admin_tools_repo.dart';

/// Admin: finds duplicate courses (same title + teacher, or same YouTube
/// playlist) and duplicate videos (same YouTube video / same link), lists
/// the groups and lets the admin delete copies, one by one or all but the
/// one with the most activity. Every delete is confirmed.
class AdminDuplicatesScreen extends StatefulWidget {
  const AdminDuplicatesScreen({super.key});

  @override
  State<AdminDuplicatesScreen> createState() => _AdminDuplicatesScreenState();
}

class _AdminDuplicatesScreenState extends State<AdminDuplicatesScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  bool _loading = true;
  String? _error;
  List<List<Map<String, dynamic>>> _courseGroups = [];
  List<List<Map<String, dynamic>>> _videoGroups = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scan();
  }

  static String? _ytId(String url) {
    final m = RegExp(r'(?:youtu\.be/|v=|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})')
        .firstMatch(url);
    return m?.group(1);
  }

  static String? _listId(String url) =>
      RegExp(r'list=([A-Za-z0-9_-]+)').firstMatch(url)?.group(1);

  Future<List<Map<String, dynamic>>> _pageAll(String table, String cols) async {
    final out = <Map<String, dynamic>>[];
    const page = 1000;
    for (var from = 0; from < 50000; from += page) {
      final rows = await _c
          .from(table)
          .select(cols)
          .order('id')
          .range(from, from + page - 1);
      out.addAll(List<Map<String, dynamic>>.from(rows as List));
      if (rows.length < page) break;
    }
    return out;
  }

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final courses = await AdminRepository.fetchAllCourses();
      final lessons = await _pageAll('lessons', 'id,course_id,title,media_url');
      List<Map<String, dynamic>> enr = const [];
      try {
        enr = await _pageAll('enrollments', 'id,course_id');
      } catch (_) {}
      final act = <String, int>{};
      for (final e in enr) {
        final k = '${e['course_id']}';
        act[k] = (act[k] ?? 0) + 1;
      }
      final byId = {for (final c in courses) '${c['id']}': c};
      final nles = <String, int>{};
      final plist = <String, Set<String>>{};
      for (final l in lessons) {
        final k = '${l['course_id']}';
        nles[k] = (nles[k] ?? 0) + 1;
        final u = '${l['media_url'] ?? ''}';
        final p = _listId(u);
        if (p != null) (plist[k] ??= {}).add(p);
      }
      for (final c in courses) {
        final k = '${c['id']}';
        c['_act'] = act[k] ?? 0;
        c['_les'] = nles[k] ?? 0;
      }

      // ---- course groups (union of title+teacher and single-playlist keys)
      final parent = <String, String>{for (final c in courses) '${c['id']}': '${c['id']}'};
      String find(String x) {
        while (parent[x] != x) {
          parent[x] = parent[parent[x]!]!;
          x = parent[x]!;
        }
        return x;
      }

      void union(String a, String b) {
        final ra = find(a), rb = find(b);
        if (ra != rb) parent[ra] = rb;
      }

      final firstByKey = <String, String>{};
      for (final c in courses) {
        final id = '${c['id']}';
        final tk = '${c['title']}'.trim().toLowerCase() +
            '|' +
            '${c['instructor_name'] ?? ''}'.trim().toLowerCase();
        final f = firstByKey['t$tk'];
        if (f == null) {
          firstByKey['t$tk'] = id;
        } else {
          union(id, f);
        }
        final pl = plist[id];
        if (pl != null && pl.length == 1) {
          final pk = 'p${pl.first}';
          final f2 = firstByKey[pk];
          if (f2 == null) {
            firstByKey[pk] = id;
          } else {
            union(id, f2);
          }
        }
      }
      final cg = <String, List<Map<String, dynamic>>>{};
      for (final c in courses) {
        cg.putIfAbsent(find('${c['id']}'), () => []).add(c);
      }
      final courseGroups = [
        for (final g in cg.values)
          if (g.length > 1) _sortKeepFirst(g)
      ];

      // ---- video groups
      final vg = <String, List<Map<String, dynamic>>>{};
      for (final l in lessons) {
        final u = '${l['media_url'] ?? ''}'.trim();
        if (u.isEmpty) continue;
        final id = _ytId(u);
        final key = id != null ? 'y$id' : 'u${u.toLowerCase()}';
        final cid = '${l['course_id']}';
        final c = byId[cid];
        l['_course'] = c == null ? '' : '${c['title']}';
        l['_act'] = act[cid] ?? 0;
        vg.putIfAbsent(key, () => []).add(l);
      }
      final videoGroups = [
        for (final g in vg.values)
          if (g.length > 1)
            (g..sort((a, b) => (b['_act'] as int).compareTo(a['_act'] as int)))
      ];
      if (!mounted) return;
      setState(() {
        _courseGroups = courseGroups;
        _videoGroups = videoGroups;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  /// Best copy first: most students, then published, then most lessons.
  List<Map<String, dynamic>> _sortKeepFirst(List<Map<String, dynamic>> g) {
    g.sort((a, b) {
      final x = (b['_act'] as int).compareTo(a['_act'] as int);
      if (x != 0) return x;
      final pa = a['status'] == 'published' ? 1 : 0;
      final pb = b['status'] == 'published' ? 1 : 0;
      if (pa != pb) return pb.compareTo(pa);
      return (b['_les'] as int).compareTo(a['_les'] as int);
    });
    return g;
  }

  String _t(String k, [Map<String, String>? a]) {
    var v = S.of(context).t(k);
    a?.forEach((x, y) => v = v.replaceAll('{$x}', y));
    return v;
  }

  Future<bool> _confirm(String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(S.of(context).t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(S.of(context).t('delete'))),
        ],
      ),
    );
    return ok == true;
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _deleteCourse(Map<String, dynamic> c) async {
    final act = c['_act'] as int;
    final ok = await _confirm(
        _t('dp_del_course'),
        _t('dp_course_info', {'t': '${c['title']}', 'l': '${c['_les']}', 'a': '$act'}) +
            (act > 0 ? _t('dp_course_warn') : ''));
    if (!ok) return;
    try {
      await AdminRepository.deleteCourse('${c['id']}');
      await AdminToolsRepository.log('course.delete_duplicate',
          entity: 'course', entityId: '${c['id']}', details: {'title': c['title']});
      _toast(_t('dp_deleted'));
      _scan();
    } catch (e) {
      if (!mounted) return;
      _toast('${S.of(context).t('generic_error')}: $e');
    }
  }

  Future<void> _cleanCourseGroup(List<Map<String, dynamic>> g) async {
    // Keep g.first; delete the others that have no students.
    final del = [for (final c in g.skip(1)) if ((c['_act'] as int) == 0) c];
    final skipped = g.length - 1 - del.length;
    if (del.isEmpty) {
      _toast(_t('dp_other_have'));
      return;
    }
    final ok = await _confirm(
        _t('dp_clean_q'),
        _t('dp_keep_course', {
              't': '${g.first['title']}',
              'a': '${g.first['_act']}',
              'l': '${g.first['_les']}',
              'd': '${del.length}'
            }) +
            (skipped > 0 ? _t('dp_skipped_n', {'s': '$skipped'}) : ''));
    if (!ok) return;
    try {
      for (final c in del) {
        await AdminRepository.deleteCourse('${c['id']}');
        await AdminToolsRepository.log('course.delete_duplicate',
            entity: 'course', entityId: '${c['id']}', details: {'title': c['title']});
      }
      _toast(_t('dp_deleted_n', {'n': '${del.length}'}));
      _scan();
    } catch (e) {
      if (!mounted) return;
      _toast('${S.of(context).t('generic_error')}: $e');
    }
  }

  Future<void> _deleteLesson(Map<String, dynamic> l) async {
    final ok = await _confirm(_t('dp_del_lesson'), _t('dp_lesson_info', {'t': '${l['title']}', 'c': '${l['_course']}'}));
    if (!ok) return;
    try {
      await AdminRepository.deleteLesson('${l['id']}');
      await AdminToolsRepository.log('lesson.delete_duplicate',
          entity: 'lesson', entityId: '${l['id']}', details: {'title': l['title']});
      _toast(_t('dp_deleted'));
      _scan();
    } catch (e) {
      if (!mounted) return;
      _toast('${S.of(context).t('generic_error')}: $e');
    }
  }

  Future<void> _cleanVideoGroup(List<Map<String, dynamic>> g) async {
    final del = g.skip(1).toList();
    final ok = await _confirm(
        _t('dp_del_videos_q'),
        _t('dp_keep_video', {
          't': '${g.first['title']}',
          'c': '${g.first['_course']}',
          'd': '${del.length}'
        }));
    if (!ok) return;
    try {
      for (final l in del) {
        await AdminRepository.deleteLesson('${l['id']}');
        await AdminToolsRepository.log('lesson.delete_duplicate',
            entity: 'lesson', entityId: '${l['id']}', details: {'title': l['title']});
      }
      _toast(_t('dp_deleted_n', {'n': '${del.length}'}));
      _scan();
    } catch (e) {
      if (!mounted) return;
      _toast('${S.of(context).t('generic_error')}: $e');
    }
  }

  Widget _groupCard(String head, List<Widget> rows, VoidCallback onClean) {
    return Card(
      margin: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(head, style: const TextStyle(fontWeight: FontWeight.w800)),
          ...rows,
          const SizedBox(height: 8),
          OutlinedButton(
              onPressed: onClean,
              child: Text(_t('dp_clean_btn'))),
        ]),
      ),
    );
  }

  List<List<Map<String, dynamic>>> get _shownCourses => _query.isEmpty
      ? _courseGroups
      : [for (final g in _courseGroups) if (g.any((r) => matchesAny(_query, r))) g];

  List<List<Map<String, dynamic>>> get _shownVideos => _query.isEmpty
      ? _videoGroups
      : [for (final g in _videoGroups) if (g.any((r) => matchesAny(_query, r))) g];

  Widget _courses() {
    final _courseGroups = _shownCourses;
    if (_courseGroups.isEmpty) {
      return Center(
          child: Text(_query.isEmpty ? _t('dp_no_courses') : _t('search_none')));
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _courseGroups.length,
      itemBuilder: (_, i) {
        final g = _courseGroups[i];
        return _groupCard(_t('dp_copies', {'t': '${g.first['title']}', 'n': '${g.length}'}), [
          for (var j = 0; j < g.length; j++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(j == 0 ? Icons.check_circle : Icons.menu_book_outlined,
                  color: j == 0 ? const Color(0xFF16A34A) : null),
              title: Text('${g[j]['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  _t('dp_row', {'s': '${g[j]['status']}', 'l': '${g[j]['_les']}', 'a': '${g[j]['_act']}'}) +
                  (j == 0 ? _t('dp_best') : '')),
              trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFE53935)),
                  onPressed: () => _deleteCourse(g[j])),
            ),
        ], () => _cleanCourseGroup(g));
      },
    );
  }

  Widget _videos() {
    final _videoGroups = _shownVideos;
    if (_videoGroups.isEmpty) {
      return Center(
          child: Text(_query.isEmpty
              ? S.of(context).t('bv_none_dup')
              : _t('search_none')));
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _videoGroups.length,
      itemBuilder: (_, i) {
        final g = _videoGroups[i];
        return _groupCard(_t('dp_times', {'t': '${g.first['title']}', 'n': '${g.length}'}), [
          for (var j = 0; j < g.length; j++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(j == 0 ? Icons.check_circle : Icons.menu_book_outlined,
                  color: j == 0 ? const Color(0xFF16A34A) : null),
              title: Text('${g[j]['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(_t('dp_video_row', {'c': '${g[j]['_course']}', 'a': '${g[j]['_act']}'})),
              trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFE53935)),
                  onPressed: () => _deleteLesson(g[j])),
            ),
        ], () => _cleanVideoGroup(g));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_t('dp_title')),
          bottom: TabBar(tabs: [
            Tab(text: _t('dp_tab_courses', {'n': '${_courseGroups.length}'})),
            Tab(text: _t('dp_tab_videos', {'n': '${_videoGroups.length}'})),
          ]),
          actions: [
            IconButton(
                icon: const Icon(Icons.verified_outlined), onPressed: _loading ? null : _scan),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text(_t('dp_scan_fail', {'e': '$_error'})))
                : Column(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: TextField(
                        decoration: InputDecoration(
                            hintText: _t('search_hint'),
                            prefixIcon: const Icon(Icons.search)),
                        onChanged: (v) => setState(() => _query = v.trim()),
                      ),
                    ),
                    Expanded(
                        child: TabBarView(children: [_courses(), _videos()])),
                  ]),
      ),
    );
  }
}
