import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/html_text.dart';
import '../../core/l10n.dart';
import '../../core/search_norm.dart';
import '../../core/tenant.dart';
import '../courses/course_details_screen.dart';
import '../exams/data/exam_models.dart';
import '../exams/exam_instructions_screen.dart';
import '../library/books_shelf.dart';
import '../library/data/library_repo.dart';
import '../tenancy/data/tenancy_repo.dart';

/// Home search: one box that looks in courses, lessons, exams and books.
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key});

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  final _c = TextEditingController();
  final _f = FocusNode();

  @override
  void initState() {
    super.initState();
    // Coming back to type again always continues at the end of the text.
    _f.addListener(() {
      if (_f.hasFocus) {
        _c.selection = TextSelection.collapsed(offset: _c.text.length);
      }
    });
  }
  Timer? _t;
  bool _busy = false;
  // A search that failed is not an empty result: say so instead of "no results".
  bool _failed = false;
  String _last = '';
  List<Map<String, dynamic>> _courses = const [];
  List<Map<String, dynamic>> _lessons = const [];
  List<Map<String, dynamic>> _exams = const [];
  List<LibraryItem> _books = const [];
  List<Map<String, dynamic>> _instructors = const [];

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void dispose() {
    _t?.cancel();
    _c.dispose();
    _f.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 350), () => _run(v));
  }

  Future<void> _run(String raw) async {
    final q = raw.replaceAll(RegExp(r'[,()%*]'), ' ').trim();
    if (q.length < 2) {
      if (mounted) {
        setState(() {
          _last = '';
          _courses = const [];
          _lessons = const [];
          _exams = const [];
          _books = const [];
          _instructors = const [];
          _busy = false;
          _failed = false;
        });
      }
      return;
    }
    setState(() => _busy = true);
    // Arabic-friendly pattern: letter variants (أ إ آ ا, ى ي, ة ه) become a
    // one-letter wildcard, diacritics are dropped, words may sit apart.
    String pt(String x) => '%${x.replaceAll(RegExp(r'[اهيى]'), '_').replaceAll(' ', '%')}%';
    final alts = crossLangQueries(q);
    final inner = alts.first.replaceAll(RegExp(r'[اهيى]'), '_').replaceAll(' ', '%');
    final pats = [for (final a in alts) pt(a)];
    String orOf(List<String> cols) =>
        [for (final p in pats) for (final c in cols) '$c.ilike.$p'].join(',');
    var failed = false;
    Future<List<Map<String, dynamic>>> safe(
        Future<dynamic> Function() f) async {
      try {
        final r = await f();
        return List<Map<String, dynamic>>.from(r as List);
      } catch (e) {
        // A table this deployment does not have (instructors, for one) is not a
        // failed search: the other kinds still came back, and a "could not
        // load" line above real results reads as if the list is incomplete.
        if (!TenancyRepository.isMissingSchema(e)) failed = true;
        return const [];
      }
    }

    final res = await Future.wait([
      safe(() => _db
          .from('courses')
          .select('id,title,field,instructor_name,cover_url')
          .eq('tenant_id', TenantContext.id)
          .inFilter('status', ['published', 'draft'])
          .or(orOf(['title', 'description', 'field', 'instructor_name']))
          .order('created_at', ascending: false)
          .limit(15).timeout(const Duration(seconds: 20))),
      safe(() => _db
          .from('lessons')
          .select('id,title,course_id,courses(title)')
          .or(orOf(['title']))
          .limit(15).timeout(const Duration(seconds: 20))),
      safe(() => _db
          .from('exams')
          .select()
          .eq('tenant_id', TenantContext.id)
          .eq('status', 'published')
          .filter('lesson_id', 'is', null)
          .or(orOf(['title', 'description']))
          .limit(15).timeout(const Duration(seconds: 20))),
      // Spec S14: instructors are a result type of their own.
      safe(() => _db
          .from('instructors')
          .select('id,name,photo_url,bio')
          .eq('tenant_id', TenantContext.id)
          .or(orOf(['name', 'bio']))
          .limit(15).timeout(const Duration(seconds: 20))),
    ]);
    var books = <LibraryItem>[];
    try {
      books = await LibraryRepository.fetchItems(query: inner, limit: 15);
    } catch (e) {
      if (!TenancyRepository.isMissingSchema(e)) failed = true;
    }
    if (!mounted || _c.text.replaceAll(RegExp(r'[,()%*]'), ' ').trim() != q) {
      return;
    }
    setState(() {
      _last = q;
      _courses = res[0];
      _lessons = res[1];
      _exams = res[2];
      _books = books;
      _instructors = res[3];
      _busy = false;
      _failed = failed;
    });
  }

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
        child: Text(t,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
      );

  Widget _row(IconData icon, String title, String sub, VoidCallback onTap) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Icon(icon),
      title: Text(decodeHtml(title), maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: sub.isEmpty
          ? null
          : Text(decodeHtml(sub), maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
    );
  }

  void _openCourse(String id) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CourseDetailsScreen(courseId: id)));

  @override
  Widget build(BuildContext context) {
    final empty = _courses.isEmpty &&
        _lessons.isEmpty &&
        _exams.isEmpty &&
        _books.isEmpty &&
        _instructors.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _c,
          focusNode: _f,
          autofocus: true,
          textDirection: dirOfText(_c.text, Directionality.of(context)),
          textAlign: TextAlign.start,
          onChanged: (v) {
            setState(() {});
            _changed(v);
          },
          textInputAction: TextInputAction.search,
          onSubmitted: _run,
          decoration: InputDecoration(
              hintText: S.of(context).t('gs_hint'),
              border: InputBorder.none),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (!_busy && _failed)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              title: Text(S.of(context).t('gs_failed')),
              trailing: TextButton(
                onPressed: _last.isEmpty ? null : () => _run(_last),
                child: Text(S.of(context).t('retry')),
              ),
            ),
          if (!_busy && !_failed && _last.isNotEmpty && empty)
            Padding(
                padding: const EdgeInsets.all(24),
                child: Center(child: Text(S.of(context).t('gs_empty')))),
          if (_courses.isNotEmpty) ...[
            _head(S.of(context).t('gs_courses')),
            for (final m in _courses)
              _row(Icons.video_library_outlined, '${m['title']}',
                  '${m['field'] ?? ''}', () => _openCourse('${m['id']}')),
          ],
          if (_instructors.isNotEmpty) ...[
            _head(S.of(context).t('gs_instructors')),
            for (final m in _instructors)
              _row(Icons.person_outline, '${m['name']}', '${m['bio'] ?? ''}',
                  () {
                // Tapping an instructor searches their name, which brings up
                // the courses they teach.
                _c.text = '${m['name']}';
                setState(() {});
                _run('${m['name']}');
              }),
          ],
          if (_lessons.isNotEmpty) ...[
            _head(S.of(context).t('gs_lessons')),
            for (final m in _lessons)
              _row(
                  Icons.play_circle_outline,
                  '${m['title']}',
                  '${(m['courses'] is Map) ? (m['courses'] as Map)['title'] ?? '' : ''}',
                  () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CourseDetailsScreen(
                          courseId: '${m['course_id']}',
                          initialLessonId: '${m['id']}')))),

          ],
          if (_exams.isNotEmpty) ...[
            _head(S.of(context).t('gs_exams')),
            for (final m in _exams)
              _row(Icons.quiz_outlined, '${m['title']}',
                  '${m['description'] ?? ''}', () {
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ExamInstructionsScreen(
                        exam: Exam.fromMap(Map<String, dynamic>.from(m)))));
              }),
          ],
          if (_books.isNotEmpty) ...[
            _head(S.of(context).t('gs_books')),
            for (final b in _books)
              _row(Icons.menu_book_rounded, b.title, b.author, () {
                LibraryRepository.bumpDownloads(b.id);
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => BookReaderScreen(item: b)));
              }),
          ],
        ],
      ),
    );
  }
}
