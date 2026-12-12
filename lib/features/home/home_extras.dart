import '../../core/net_stats.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../core/cached_avatar.dart';
import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../courses/course_details_screen.dart';
import '../courses/courses_screen.dart';

import '../courses/data/course_models.dart';
import '../courses/data/courses_repo.dart';
import '../exams/data/exam_models.dart';
import '../exams/data/exams_repo.dart';
import '../exams/exam_instructions_screen.dart';
import '../planner/study_planner_screen.dart';
import 'home_blocks.dart' show homeLastShown;
import 'home_widgets.dart';

Widget _title(BuildContext context, String t, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Expanded(
          child: Text(t,
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.onSurface)),
        ),
        if (trailing != null) trailing,
      ]),
    );

/// "خطتك النهاردة": three small steps, opens the study planner.
class HomePlanCard extends StatelessWidget {
  const HomePlanCard({super.key, this.continueTitle, this.onContinue});

  final String? continueTitle;
  final VoidCallback? onContinue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget step(IconData i, String t, {VoidCallback? onTap}) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                    color: scheme.surface, shape: BoxShape.circle),
                child: Icon(i, size: 18, color: scheme.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(t,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13))),
            ]),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(context, S.of(context).t('home_plan_title'),
          trailing: TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const StudyPlannerScreen())),
              child: Text(S.of(context).t('home_plan_open')))),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(16)),
        child: Column(children: [
          step(Icons.play_arrow_rounded,
              continueTitle == null || continueTitle!.isEmpty
                  ? S.of(context).t('home_plan_start')
                  : S.of(context)
                      .t('home_plan_continue')
                      .replaceFirst('{t}', continueTitle!),
              onTap: onContinue),
          step(Icons.check_circle_outline,
              S.of(context).t('home_plan_step_exam')),
          step(Icons.menu_book_outlined,
              S.of(context).t('home_plan_step_book')),
        ]),
      ),
      const SizedBox(height: 24),
    ]);
  }
}

/// Quote / tip of the day, rotating by date.
class HomeQuote extends StatelessWidget {
  const HomeQuote({super.key});


  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final day = now.difference(DateTime(now.year)).inDays;
    final loc = S.of(context);
    final tips = [
      for (var i = 1; i <= 10; i++) loc.t('tip_$i'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            gradient: LinearGradient(
                colors: [scheme.primary, scheme.primary.withValues(alpha: .75)]),
            borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Icon(Icons.auto_awesome, color: scheme.onPrimary),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(S.of(context).t('home_tip_label'),
                    style: TextStyle(
                        color: scheme.onPrimary.withValues(alpha: .85),
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(tips[day % tips.length],
                    style: TextStyle(
                        color: scheme.onPrimary,
                        fontWeight: FontWeight.w700,
                        height: 1.4)),
              ])),
        ]),
      ),
      const SizedBox(height: 24),
    ]);
  }
}

/// Standalone exams suggested to the student.
class HomeSuggestedExams extends StatefulWidget {
  const HomeSuggestedExams({super.key});

  @override
  State<HomeSuggestedExams> createState() => _HomeSuggestedExamsState();
}

class _HomeSuggestedExamsState extends State<HomeSuggestedExams> {
  static List<Exam> _pool = const [];
  List<Exam> _exams = const [];

  void _pickE() => _exams = _pool
      .take(RemoteUi.limit('home_exams_count', 8).round().clamp(1, 100))
      .toList();

  /// Exams the student can actually sit right now: inside their availability
  /// window, open to everyone or to a course they are enrolled in, and with an
  /// attempt left. This is his "available exams" section, not a random pool.
  Future<void> _loadE() async {
    var mine = const <String>[];
    try {
      final courses = await CoursesRepository.fetchMyCourses();
      mine = [for (final c in courses) c.id];
    } catch (_) {}
    final now = DateTime.now();
    final r = await ExamsRepository.fetchExams();
    _pool = [
      for (final e in r)
        if ((e.availableFrom == null || !e.availableFrom!.isAfter(now)) &&
            (e.availableUntil == null || !e.availableUntil!.isBefore(now)) &&
            (e.courseId == null || mine.contains(e.courseId)) &&
            e.attemptCount < e.maxAttempts)
          e
    ];
    if (mounted && _exams.isEmpty) setState(_pickE);
  }

  @override
  void initState() {
    super.initState();
    if (_pool.isNotEmpty) _pickE();
    _loadE().catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (_exams.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(context, S.of(context).t('home_exams_title')),
      SizedBox(
        height: 112,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
          itemCount: _exams.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) {
            final e = _exams[i];
            return InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ExamInstructionsScreen(exam: e))),
              child: Container(
                width: 190,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.quiz_outlined, color: scheme.primary),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Text(e.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13)),
                      ),
                    ]),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 24),
    ]);
  }
}

/// Newest courses.
class HomeNewCourses extends StatefulWidget {
  const HomeNewCourses({super.key, this.exclude = const {}});

  /// Course ids already shown in another Home section.
  final Set<String> exclude;

  @override
  State<HomeNewCourses> createState() => _HomeNewCoursesState();
}

class _HomeNewCoursesState extends State<HomeNewCourses> {
  List<Course> _list = const [];

  // Changes on every open/refresh: drawn from the newest ~200 courses, those
  // not shown last time first, so new ones keep coming forward.
  List<Course> _pick(List<Course> r) {
    final want = RemoteUi.limit('home_new_courses_count', 8).round().clamp(1, 100);
    // Drafts are admin-only rows; never feature them on Home whatever the
    // course is called.
    final pool =
        r.where((c) => c.status != 'draft').take(200).toList();
    final last = homeLastShown['nc'] ?? const <String>{};
    final fresh = pool.where((c) => !last.contains(c.id)).toList()..shuffle(math.Random());
    final stale = pool.where((c) => last.contains(c.id)).toList()..shuffle(math.Random());
    final res = [...fresh, ...stale].take(want).toList();
    homeLastShown['nc'] = {for (final c in res) c.id};
    return res;
  }

  @override
  void initState() {
    super.initState();
    if (CoursesScreen.cache.isNotEmpty) _list = _pick(CoursesScreen.cache);
    if (_list.isEmpty) {
      CoursesRepository.fetchCourses(limit: 150).then((r) {
        if (mounted) setState(() => _list = _pick(r));
      }).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_list.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(context, S.of(context).t('home_new_title')),
      SizedBox(
        height: 250,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
          itemCount: _list.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => FeaturedCourseCard(course: _list[i]),
        ),
      ),
      const SizedBox(height: 24),
    ]);
  }
}

/// A different set of lesson videos from inside the courses on every visit.
/// The pool is fetched once (random slice) and kept in memory, so remounting
/// the section only reshuffles it, instantly.
class HomeVideos extends StatefulWidget {
  const HomeVideos({super.key});

  /// Emptied on pull-to-refresh so the next build fetches a new random slice.
  static List<Map<String, dynamic>> pool = [];

  /// Fills [pool] once (random slice of lessons that have a YouTube video).
  static Future<void> ensurePool() async {
    if (pool.isNotEmpty) return;
    final db = Supabase.instance.client;
    String? yt(String? url) => url == null
        ? null
        : RegExp(r'(?:youtu\.be/|v=|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})').firstMatch(url)?.group(1);
    Future<List<Map<String, dynamic>>> slice(int off) async {
      final r = await db
          .from('lessons')
          .select('id,title,course_id,media_url,courses(title)')
          .not('media_url', 'is', null)
          .range(off, off + 79);
      return List<Map<String, dynamic>>.from(r as List)
          .where((x) => yt('${x['media_url']}') != null)
          .toList();
    }

    try {
      var r = <Map<String, dynamic>>[];
      try {
        // Server function (part59): videos from ALL published courses, also
        // those the student is not enrolled in (RLS hides those lessons).
        final rp = await db.rpc('home_video_pool', params: {'p_courses': 120, 'p_per': 3});
        for (final x in List<Map<String, dynamic>>.from(rp as List)) {
          if (yt('${x['media_url']}') == null) continue;
          r.add({
            'id': x['id'],
            'title': x['title'],
            'course_id': x['course_id'],
            'media_url': x['media_url'],
            'courses': {'title': x['course_title']},
          });
        }
      } catch (_) {}
      if (r.length < 6) {
        // The student's own courses: lessons of every active enrollment
        // (RLS only returns those), a few per course, mixed.
        try {
          final uid = db.auth.currentUser?.id;
          if (uid != null) {
            final er = await CoursesRepository.fetchMyCourses();
            final eids = {for (final e in er) e.id}.toList()
              ..shuffle(math.Random());
            if (eids.isNotEmpty) {
              final lr = await db
                  .from('lessons')
                  .select('id,title,course_id,media_url,courses(title)')
                  .inFilter('course_id', eids.take(120).toList())
                  .not('media_url', 'is', null)
                  .limit(1500);
              final per = <String, int>{};
              final seen = {for (final x in r) '${x['id']}'};
              final all = List<Map<String, dynamic>>.from(lr as List)..shuffle(math.Random());
              for (final x in all) {
                if (yt('${x['media_url']}') == null || !seen.add('${x['id']}')) continue;
                final k = '${x['course_id']}';
                if ((per[k] ?? 0) >= 4) continue;
                per[k] = (per[k] ?? 0) + 1;
                r.add(x);
              }
            }
          }
        } catch (_) {}
      }
      if (r.length < 6) {
        try {
          // Many different courses: pick random published courses first, then a
          // few lessons from each, so the pool is never one course's videos.
          final cr = await CoursesRepository.fetchCourses(limit: 150);
          final ids = [for (final c in cr) c.id]..shuffle(math.Random());
          final pick = ids.take(90).toList();
          if (pick.isNotEmpty) {
            final lr = await db
                .from('lessons')
                .select('id,title,course_id,media_url,courses(title)')
                .inFilter('course_id', pick)
                .not('media_url', 'is', null)
                .limit(1500);
            final per = <String, int>{};
            final all = List<Map<String, dynamic>>.from(lr as List)..shuffle(math.Random());
            for (final x in all) {
              if (yt('${x['media_url']}') == null) continue;
              final k = '${x['course_id']}';
              if ((per[k] ?? 0) >= 3) continue;
              per[k] = (per[k] ?? 0) + 1;
              r.add(x);
            }
          }
        } catch (_) {}
      }
      if (r.length < 6) {
        try {
          r = await slice(math.Random().nextInt(1500));
        } catch (_) {}
      }
      if (r.length < 6) r = await slice(0);
      pool = r;
    } catch (_) {}
  }

  @override
  State<HomeVideos> createState() => _HomeVideosState();
}

class _HomeVideosState extends State<HomeVideos> {
  List<Map<String, dynamic>> _list = const [];

  static String? _yt(String? url) {
    if (url == null) return null;
    final m = RegExp(r'(?:youtu\.be/|v=|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})')
        .firstMatch(url);
    return m?.group(1);
  }

  void _pick() {
    final l = [...HomeVideos.pool]..shuffle(math.Random());
    // One video per course so the same course never repeats in the row.
    final seen = <String>{};
    final want = RemoteUi.limit('home_videos_count', 12).round().clamp(1, 100);
    final picked = [
      for (final x in l)
        if (seen.add('${x['course_id']}')) x
    ].take(want).toList();
    // Few courses available: fill with more lessons so the row is never one video.
    if (picked.length < want) {
      final ids = {for (final x in picked) '${x['id']}'};
      for (final x in l) {
        if (picked.length >= want) break;
        if (ids.add('${x['id']}')) picked.add(x);
      }
    }
    _list = picked;
  }

  @override
  void initState() {
    super.initState();
    if (HomeVideos.pool.isNotEmpty) {
      _pick();
    } else {
      _fetch();
    }
  }

  Future<void> _fetch() => NetStats.scope('home_extras', _fetchZ);

  Future<void> _fetchZ() async {
    await HomeVideos.ensurePool();
    if (mounted) setState(_pick);
  }


  @override
  Widget build(BuildContext context) {
    if (_list.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(context, S.of(context).t('home_videos_title')),
      LayoutBuilder(builder: (context, box) {
        final tw = box.maxWidth >= 600 ? 280.0 : 190.0;
        return SizedBox(
        height: tw * 9 / 16 + 62,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
          itemCount: _list.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (_, i) {
            final x = _list[i];
            final id = _yt('${x['media_url']}');
            final cn = (x['courses'] is Map) ? '${x['courses']['title'] ?? ''}' : '';
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => CourseDetailsScreen(courseId: '${x['course_id']}'))),
              child: SizedBox(
                width: tw,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: CachedImage('https://i.ytimg.com/vi/$id/hqdefault.jpg',
                          cacheWidth: 560,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black12)),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('${x['title']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  if (cn.isNotEmpty)
                    Text(cn,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10.5, color: Colors.black54)),
                ]),
              ),
            );
          },
        ),
      );
      }),
      const SizedBox(height: 20),
    ]);
  }
}
