import 'package:flutter/material.dart';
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

  Future<bool> _confirm(String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف')),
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
        'حذف الكورس؟',
        '${c['title']}\n${c['_les']} درس · $act طالب مشترك'
            '${act > 0 ? '\nتنبيه: فيه طلاب مشتركين في النسخة دي.' : ''}');
    if (!ok) return;
    try {
      await AdminRepository.deleteCourse('${c['id']}');
      await AdminToolsRepository.log('course.delete_duplicate',
          entity: 'course', entityId: '${c['id']}', details: {'title': c['title']});
      _toast('تم الحذف');
      _scan();
    } catch (e) {
      _toast('تعذر الحذف: $e');
    }
  }

  Future<void> _cleanCourseGroup(List<Map<String, dynamic>> g) async {
    // Keep g.first; delete the others that have no students.
    final del = [for (final c in g.skip(1)) if ((c['_act'] as int) == 0) c];
    final skipped = g.length - 1 - del.length;
    if (del.isEmpty) {
      _toast('النسخ التانية فيها طلاب، مش هتتحذف أوتوماتيك.');
      return;
    }
    final ok = await _confirm(
        'حذف المكرر وإبقاء الأفضل؟',
        'هيتبقى: ${g.first['title']} (${g.first['_act']} طالب، ${g.first['_les']} درس)\n'
            'هيتحذف: ${del.length} نسخة'
            '${skipped > 0 ? '\n$skipped نسخة فيها طلاب هتفضل زي ما هي.' : ''}');
    if (!ok) return;
    try {
      for (final c in del) {
        await AdminRepository.deleteCourse('${c['id']}');
        await AdminToolsRepository.log('course.delete_duplicate',
            entity: 'course', entityId: '${c['id']}', details: {'title': c['title']});
      }
      _toast('تم حذف ${del.length}');
      _scan();
    } catch (e) {
      _toast('تعذر الحذف: $e');
    }
  }

  Future<void> _deleteLesson(Map<String, dynamic> l) async {
    final ok = await _confirm('حذف الدرس؟', '${l['title']}\nمن كورس: ${l['_course']}');
    if (!ok) return;
    try {
      await AdminRepository.deleteLesson('${l['id']}');
      await AdminToolsRepository.log('lesson.delete_duplicate',
          entity: 'lesson', entityId: '${l['id']}', details: {'title': l['title']});
      _toast('تم الحذف');
      _scan();
    } catch (e) {
      _toast('تعذر الحذف: $e');
    }
  }

  Future<void> _cleanVideoGroup(List<Map<String, dynamic>> g) async {
    final del = g.skip(1).toList();
    final ok = await _confirm(
        'حذف الفيديوهات المكررة؟',
        'هيتبقى: ${g.first['title']} (كورس: ${g.first['_course']})\n'
            'هيتحذف: ${del.length} درس مكرر');
    if (!ok) return;
    try {
      for (final l in del) {
        await AdminRepository.deleteLesson('${l['id']}');
        await AdminToolsRepository.log('lesson.delete_duplicate',
            entity: 'lesson', entityId: '${l['id']}', details: {'title': l['title']});
      }
      _toast('تم حذف ${del.length}');
      _scan();
    } catch (e) {
      _toast('تعذر الحذف: $e');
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
          const SizedBox(height: 6),
          OutlinedButton(
              onPressed: onClean,
              child: const Text('احذف المكرر وأبقِ الأكثر نشاطاً')),
        ]),
      ),
    );
  }

  Widget _courses() {
    if (_courseGroups.isEmpty) {
      return const Center(child: Text('مفيش كورسات مكررة'));
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _courseGroups.length,
      itemBuilder: (_, i) {
        final g = _courseGroups[i];
        return _groupCard('${g.first['title']} (${g.length} نسخ)', [
          for (var j = 0; j < g.length; j++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(j == 0 ? Icons.check_circle : Icons.menu_book_outlined,
                  color: j == 0 ? const Color(0xFF16A34A) : null),
              title: Text('${g[j]['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${g[j]['status']} · ${g[j]['_les']} درس · ${g[j]['_act']} طالب'
                  '${j == 0 ? ' · الأفضل' : ''}'),
              trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFE53935)),
                  onPressed: () => _deleteCourse(g[j])),
            ),
        ], () => _cleanCourseGroup(g));
      },
    );
  }

  Widget _videos() {
    if (_videoGroups.isEmpty) {
      return const Center(child: Text('مفيش فيديوهات مكررة'));
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _videoGroups.length,
      itemBuilder: (_, i) {
        final g = _videoGroups[i];
        return _groupCard('${g.first['title']} (${g.length} مرات)', [
          for (var j = 0; j < g.length; j++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(j == 0 ? Icons.check_circle : Icons.menu_book_outlined,
                  color: j == 0 ? const Color(0xFF16A34A) : null),
              title: Text('${g[j]['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('كورس: ${g[j]['_course']} · ${g[j]['_act']} طالب'),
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
          title: const Text('فحص المكرر'),
          bottom: TabBar(tabs: [
            Tab(text: 'كورسات (${_courseGroups.length})'),
            Tab(text: 'فيديوهات (${_videoGroups.length})'),
          ]),
          actions: [
            IconButton(
                icon: const Icon(Icons.verified_outlined), onPressed: _loading ? null : _scan),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text('تعذر الفحص: $_error'))
                : TabBarView(children: [_courses(), _videos()]),
      ),
    );
  }
}
