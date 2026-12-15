import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/disk_cache.dart';
import '../../../core/search_norm.dart';
import '../../../core/scoped_cache.dart';
import '../../../core/tenant.dart';

import 'course_models.dart';

/// All Supabase access for the courses feature lives here.
/// RLS on the server is the real gate; these queries assume a signed-in user.
class CoursesRepository {
  CoursesRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  static String get _uid => _c.auth.currentUser!.id;

  /// Columns a list or card needs. The long description is left out (it
  /// is only fetched on the course details screen), which keeps the list
  /// download small.
  static const String listCols =
      'id,title,cover_url,field,level,instructor_name,language,hours,price,'
      'currency,status,visibility,lessons_sequential,instructor_photo_url,'
      'discount_percent,discount_starts_at,discount_ends_at,created_at,'
      'tenant_id,available_at,available_until,source_note';

  static List<Course>? _listCache;
  static int _listCacheLimit = 0;
  static String? _listCacheTenant;
  static DateTime _listCacheAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<Course>>? _listBusy;
  static int _listBusyLimit = 0;

  /// Drops the short-lived list cache (pull to refresh, after edits).
  static void invalidateList() {
    _listCache = null;
    _listBusy = null;
    _mine = null;
    _mineBusy = null;
    ScopedCache.invalidateAll();
  }

  // My courses: kept 5 minutes, one request at a time, only for the same
  // user and organization.
  static List<Course>? _mine;
  static String? _mineScope;
  static DateTime _mineAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<Course>>? _mineBusy;
  static bool _hooked = false;

  static void _hook() {
    if (_hooked) return;
    _hooked = true;
    ScopedCache.onClear(() {
      _mine = null;
      _listCache = null;
      _mineBusy = null;
      _listBusy = null;
      // Signing out also drops the copy saved on the device.
      DiskCache.clear();
    });
  }

  static List<Map<String, dynamic>>? _facets;
  static String? _facetsScope;
  static DateTime _facetsAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<Map<String, dynamic>>>? _facetsBusy;

  /// field, cover_url and status of every course: one shared request for
  /// the category chips and the Discover tiles (kept 10 minutes).
  static Future<List<Map<String, dynamic>>> facets() {
    if (_facets != null &&
        _facetsScope == _scope &&
        DateTime.now().difference(_facetsAt).inMinutes < 10) {
      return Future.value(_facets!);
    }
    if (_facetsBusy != null) return _facetsBusy!;
    final sc = _scope;
    final f = _facetsRaw().then((r) {
      final l = [for (final m in r) Map<String, dynamic>.from(m as Map)];
      _facets = l;
      _facetsScope = sc;
      _facetsAt = DateTime.now();
      return l;
    });
    _facetsBusy = f;
    f.whenComplete(() {
      if (identical(_facetsBusy, f)) _facetsBusy = null;
    });
    return f;
  }

  static Future<List> _facetsRaw() async {
    try {
      // SQL part 67: one row per category (needs course_facets()).
      final r = await _c.rpc('course_facets', params: {'p_tenant': TenantContext.id});
      if (r is List) return r;
    } catch (_) {}
    return await _c
        .from('courses')
        .select('field,cover_url,status')
        .inFilter('status', ['published', 'draft'])
        .eq('tenant_id', TenantContext.id)
        .limit(4000).timeout(const Duration(seconds: 20));
  }

  static String get _scope => '${_c.auth.currentUser?.id}|${TenantContext.id}';

  static Future<List<Course>> fetchMyCourses({bool fresh = false}) {
    _hook();
    if (fresh) return _fetchMyCoursesRaw();
    if (_mine != null &&
        _mineScope == _scope &&
        DateTime.now().difference(_mineAt).inSeconds < 300) {
      return Future.value(_mine!);
    }
    if (_mineBusy != null) return _mineBusy!;
    final sc = _scope;
    final f = _fetchMyCoursesRaw().then((r) {
      if (_scope == sc) {
        _mine = r;
        _mineScope = sc;
        _mineAt = DateTime.now();
      }
      return r;
    });
    _mineBusy = f;
    f.whenComplete(() {
      if (identical(_mineBusy, f)) _mineBusy = null;
    });
    return f;
  }

  /// Published courses, newest first, optional free-text filter. The same
  /// list asked for by several screens at once (Home blocks, Courses tab)
  /// is downloaded once and reused for 5 minutes.
  static Future<List<Course>> fetchCourses({String? query, int limit = 300}) {
    _hook();
    if (query != null && query.trim().isNotEmpty) {
      return _fetchCoursesRaw(query: query, limit: limit);
    }
    final fresh = DateTime.now().difference(_listCacheAt).inSeconds < 300;
    if (_listCache != null &&
        fresh &&
        _listCacheTenant == _scope &&
        _listCacheLimit >= limit) {
      return Future.value(_listCache!);
    }
    if (_listBusy != null && _listBusyLimit >= limit) return _listBusy!;
    final big = limit;
    _listBusyLimit = big;
    final f = _fetchCoursesRaw(limit: big).then((r) {
      _listCache = r;
      _listCacheLimit = big;
      _listCacheTenant = _scope;
      _listCacheAt = DateTime.now();
      return r;
    });
    _listBusy = f;
    f.whenComplete(() {
      if (identical(_listBusy, f)) _listBusy = null;
    });
    return f;
  }

  static Future<List<Course>> _fetchCoursesRaw(
      {String? query, int limit = 300}) async {
    // The server (RLS) decides who may see drafts: tenant admins get them,
    // students only ever get published rows.
    const admin = true;
    var q = _c
        .from('courses')
        .select(listCols)
        .inFilter('status', ['published', 'draft'])
        .eq('tenant_id', TenantContext.id);
    if (query != null && query.trim().isNotEmpty) {
      // Same matching as the search box: Arabic letter variants match each
      // other, words may sit apart, and an Arabic subject word finds the
      // English one.
      final pats = <String>{
        for (final a in crossLangQueries(query.trim()))
          '%${a.replaceAll(RegExp(r'[اهيى]'), '_').replaceAll(' ', '%')}%',
      };
      q = q.or([
        for (final pat in pats)
          ...['title.ilike.$pat', 'description.ilike.$pat', 'field.ilike.$pat'],
      ].join(','));
    }
    final rows = await q
        .order('created_at', ascending: false)
        .limit(limit).timeout(const Duration(seconds: 20));
    // One entry per course: same id, or the same title and teacher imported
    // twice (a published copy wins over a draft copy).
    final byKey = <String, Map<String, dynamic>>{};
    final order = <String>[];
    for (final m in rows) {
      final titleKey = '${m['title']}'.trim().toLowerCase();
      final teacherKey = '${m['instructor_name'] ?? ''}'.trim().toLowerCase();
      final k = '$titleKey|$teacherKey';
      final old = byKey[k];
      if (old == null) {
        byKey[k] = m;
        order.add(k);
      } else if (old['status'] == 'draft' && m['status'] == 'published') {
        byKey[k] = m;
      }
    }
    final seenIds = <String>{};
    final uniq = [
      for (final k in order)
        if (seenIds.add('${byKey[k]!['id']}')) byKey[k]!
    ];
    // Keep a copy on the device: the next cold start shows these rows before
    // the network answers (and when there is no network at all).
    if (query == null || query.trim().isEmpty) {
      DiskCache.save('courses', uniq);
    }
    return _mergeSocial(uniq.map((m) {
      // Admins also see drafts (marked); students only ever get published.
      if (admin && m['status'] == 'draft') {
        return Course.fromMap({...m, 'title': '${m['title']}  (مسودة / draft)'});
      }
      return Course.fromMap(m);
    }).toList());
  }

  /// Merges favorites and rating stats into courses.
  static Future<List<Course>> _mergeSocial(List<Course> courses) async {
    if (courses.isEmpty) return courses;
    Future<Set<String>> favF() async {
      try {
        final favRows = await _c
            .from('favorites')
            .select('course_id')
            .eq('user_id', _uid)
            .eq('tenant_id', TenantContext.id)
            .limit(2000);
        return favRows.map((m) => m['course_id'] as String).toSet();
      } catch (_) {
        return <String>{};
      }
    }

    final favFuture = favF();
    final ratingSum = <String, double>{};
    final ratingCount = <String, int>{};
    var gotStats = false;
    try {
      // One small row per course (needs the course_rating_stats view).
      final statIds = courses.map((c) => c.id).toList();
      final sq = _c.from('course_rating_stats').select('course_id, n, avg_rating');
      final stats = statIds.length <= 60
          ? await sq.inFilter('course_id', statIds)
          : await sq.limit(5000);
      for (final m in stats) {
        final id = m['course_id'] as String;
        final n = (m['n'] as num?)?.toInt() ?? 0;
        ratingCount[id] = n;
        ratingSum[id] = ((m['avg_rating'] as num?)?.toDouble() ?? 0) * n;
      }
      gotStats = true;
    } catch (_) {}
    if (!gotStats) {
      try {
        final ids = courses.map((c) => c.id).toList();
        final reviewRows = await _c
            .from('course_reviews')
            .select('course_id, rating')
            .inFilter('course_id', ids.take(300).toList());
        for (final m in reviewRows) {
          final id = m['course_id'] as String;
          ratingSum[id] =
              (ratingSum[id] ?? 0) + ((m['rating'] as num?)?.toDouble() ?? 0);
          ratingCount[id] = (ratingCount[id] ?? 0) + 1;
        }
      } catch (_) {}
    }
    final favorites = await favFuture;
    return [
      for (final c in courses)
        c.withSocial(
          isFavorite: favorites.contains(c.id),
          ratingAvg: (ratingCount[c.id] ?? 0) > 0
              ? ratingSum[c.id]! / ratingCount[c.id]!
              : null,
          ratingCount: ratingCount[c.id] ?? 0,
        ),
    ];
  }

  /// Student removes a course from their own account.
  static Future<void> unenroll(String courseId) async {
    invalidateList();
    final r = await _c
        .from('enrollments')
        .delete()
        .eq('user_id', _uid)
        .eq('course_id', courseId)
        .select('id');
    if (r.isEmpty) throw Exception('not removed');
  }

  static Future<List> _progressRows() async {
    try {
      final r = await _c.rpc('my_course_progress');
      if (r is List) return r;
    } catch (_) {}
    return await _c.from('course_progress_summary').select().eq('user_id', _uid);
  }

  /// Courses the current user is enrolled in, with progress percent.
  static Future<List<Course>> _fetchMyCoursesRaw() async {
    final both = await Future.wait<dynamic>([
      _c
          .from('enrollments')
          .select('*, courses($listCols)')
          .eq('user_id', _uid)
          .eq('status', 'active')
          .eq('tenant_id', TenantContext.id)
          .order('created_at', ascending: false),
      _progressRows(),
    ]);
    final rows = both[0] as List;
    final progressRows = both[1] as List;
    final percentByCourse = <String, int>{
      for (final p in progressRows)
        p['course_id'] as String: (p['percent'] as num?)?.toInt() ?? 0,
    };
    final result = _myCoursesFromRows(rows, percentByCourse);
    // Keep a copy on the device, with the progress percentage folded in, so
    // the progress bars are right before the network answers.
    final saveRows = <Map<String, dynamic>>[];
    for (final m in rows) {
      final map = Map<String, dynamic>.from(m as Map);
      map['_percent'] = percentByCourse[_courseIdOf(map)] ?? 0;
      saveRows.add(map);
    }
    DiskCache.save('my_courses', saveRows);
    return result;
  }

  static String _courseIdOf(Map m) {
    final c = m['courses'];
    if (c is Map) return '${c['id'] ?? ''}';
    return '';
  }

  static List<Course> _myCoursesFromRows(
      List rows, Map<String, int> percentByCourse) {
    final result = <Course>[];
    for (final m in rows) {
      final e = Enrollment.fromMap(m);
      final course = e.course;
      if (course == null) continue;
      result.add(Course(
        id: course.id,
        title: course.title,
        description: course.description,
        coverUrl: course.coverUrl,
        field: course.field,
        level: course.level,
        instructorName: course.instructorName,
        language: course.language,
        prerequisites: course.prerequisites,
        hours: course.hours,
        price: course.price,
        discountPercent: course.discountPercent,
        discountStartsAt: course.discountStartsAt,
        discountEndsAt: course.discountEndsAt,
        currency: course.currency,
        status: course.status,
        visibility: course.visibility,
        lessonsSequential: course.lessonsSequential,
        isEnrolled: true,
        progressPercent: percentByCourse[course.id] ?? 0,
        enrollmentStatus: e.status,
      ));
    }
    return result;
  }

  /// The device copy of the student's favorite courses.
  static Future<List<Course>> savedFavorites() async {
    final rows = await DiskCache.load('favorites');
    if (rows.isEmpty) return const [];
    try {
      final courses = <Course>[];
      for (final m in rows) {
        courses.add(Course.fromMap(Map<String, dynamic>.from(m))
            .withSocial(isFavorite: true));
      }
      return await _mergeSocial(courses);
    } catch (_) {
      return const [];
    }
  }

  /// The device copy of the student's own courses: shown at once on a cold
  /// start while the live list is still loading.
  static Future<List<Course>> savedMyCourses() async {
    final rows = await DiskCache.load('my_courses');
    if (rows.isEmpty) return const [];
    final percent = <String, int>{
      for (final m in rows)
        _courseIdOf(m): (m['_percent'] as num?)?.toInt() ?? 0,
    };
    try {
      return _myCoursesFromRows(rows, percent);
    } catch (_) {
      return const [];
    }
  }

  /// The device copy of the whole course list: shown at once on a cold start
  /// while the live list is still loading.
  static Future<List<Course>> savedCourses() async {
    final rows = await DiskCache.load('courses');
    if (rows.isEmpty) return const [];
    final out = <Course>[];
    for (final m in rows) {
      try {
        out.add(Course.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  /// One course with its sections and lessons, merged with the current
  /// user's enrollment and progress state.
  /// Members count + a few avatars (needs SQL part 23; zeros otherwise).
  static Future<({int n, List<String> avatars})> fetchMembers(
      String courseId) async {
    try {
      final r = await _c.rpc('course_members', params: {'p_course': courseId});
      final m = Map<String, dynamic>.from(r as Map);
      return (
        n: (m['n'] as num?)?.toInt() ?? 0,
        avatars: [for (final a in (m['avatars'] as List? ?? const [])) '$a'],
      );
    } catch (_) {
      return (n: 0, avatars: <String>[]);
    }
  }

  /// Live sessions linked to the course, soonest first (weekly calendar).
  static Future<List<Map<String, dynamic>>> fetchCourseLives(
      String courseId) async {
    try {
      final rows = await _c
          .from('live_sessions')
          .select('id, title, starts_at, duration_minutes, status')
          .eq('course_id', courseId)
          .order('starts_at');
      return List<Map<String, dynamic>>.from(rows);
    } catch (_) {
      return [];
    }
  }

  static Future<CourseDetails> fetchCourseDetails(String courseId) async {
    final courseMap = await _c
        .from('courses')
        .select('*, course_sections(*, lessons(*))')
        .eq('id', courseId)
        .single();
    final course = Course.fromMap(courseMap);
    final sectionsRaw = (courseMap['course_sections'] as List?) ?? const [];
    final sectionsAll = sectionsRaw
        .map((e) => CourseSection.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    // The same video twice in one course is shown once (first one kept).
    final seenVideos = <String>{};
    String? videoKey(String? u) {
      if (u == null || u.trim().isEmpty) return null;
      final m = RegExp(r'(?:[?&]v=|youtu\.be/|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})')
          .firstMatch(u);
      return m?.group(1) ?? u.trim();
    }

    final sections = [
      for (final sec in sectionsAll)
        CourseSection(
          id: sec.id,
          courseId: sec.courseId,
          title: sec.title,
          sortOrder: sec.sortOrder,
          lessons: [
            // Hidden lessons (admin-hidden or auto-hidden after a broken
            // video) are not shown to students, so they must not sit in the
            // progress total either: that is what kept progress stuck
            // around 88-90%.
            for (final l in sec.lessons)
              if (!l.isHidden &&
                  (videoKey(l.mediaUrl) == null ||
                      seenVideos.add(videoKey(l.mediaUrl)!)))
                l
          ],
        )
    ];

    final lessonIds = <String>[
      for (final s in sections) ...s.lessons.map((l) => l.id),
    ];
    // Enrollment, progress and social data are independent: ask together.
    final fEnroll = _c
        .from('enrollments')
        .select('id')
        .eq('user_id', _uid)
        .eq('course_id', courseId)
        .eq('status', 'active')
        .maybeSingle();
    final Future<List<Map<String, dynamic>>> fProg = lessonIds.isEmpty
        ? Future.value(<Map<String, dynamic>>[])
        : _c
            .from('lesson_progress')
            .select()
            .eq('user_id', _uid)
            .inFilter('lesson_id', lessonIds)
            .then((r) => List<Map<String, dynamic>>.from(r));
    final fSocial = _mergeSocial([course]);
    final enrollment = await fEnroll;
    final enrolled = enrollment != null;
    final progressRows = await fProg;
    final progress = <String, LessonProgress>{
      for (final m in progressRows)
        m['lesson_id'] as String: LessonProgress.fromMap(m),
    };

    // Lessons locked until the previous lesson's exam is passed (server decides).
    var locked = <String>{};
    if (enrolled) {
      try {
        final r = await _c.rpc('locked_lessons', params: {'p_course': courseId});
        locked = {for (final x in (r as List)) '$x'};
      } catch (_) {}
    }

    Lesson merge(Lesson l) {
      final p = progress[l.id];
      return l.copyWith(
        completed: p?.completed ?? false,
        positionSeconds: p?.positionSeconds ?? 0,
        accessible: (enrolled || l.isFreePreview) &&
            !locked.contains(l.id) &&
            !(l.availability == 'date' &&
                l.availableAt != null &&
                l.availableAt!.isAfter(DateTime.now())),
      );
    }

    final mergedSections = sections
        .map((s) => CourseSection(
              id: s.id,
              courseId: s.courseId,
              title: s.title,
              sortOrder: s.sortOrder,
              lessons: s.lessons.where((l) => !l.isHidden).map(merge).toList(),
            ))
        .toList();

    final mergedCourse = (await fSocial).first;
    // Keep this course on the device, so opening it again with no signal
    // shows its lessons instead of an error.
    DiskCache.save('course_$courseId', <Map<String, dynamic>>[
      {'kind': 'course', 'row': courseMap},
      {'kind': 'meta', 'enrolled': enrolled},
      {'kind': 'progress', 'rows': progressRows},
    ]);
    return CourseDetails(
      course: mergedCourse,
      sections: mergedSections,
      enrolled: enrolled,
      progress: progress,
    );
  }

  /// The device copy of one course, saved the last time it was opened. Built
  /// with the same factories as the live read, and with the same rules for
  /// hidden lessons and a video that appears twice.
  static Future<CourseDetails?> savedDetails(String courseId) async {
    final saved = await DiskCache.load('course_$courseId');
    if (saved.isEmpty) return null;
    Map<String, dynamic>? courseRow;
    var enrolled = false;
    final progressRows = <Map<String, dynamic>>[];
    for (final r in saved) {
      final kind = r['kind'];
      if (kind == 'course' && r['row'] is Map) {
        courseRow = Map<String, dynamic>.from(r['row'] as Map);
      } else if (kind == 'meta') {
        enrolled = r['enrolled'] == true;
      } else if (kind == 'progress' && r['rows'] is List) {
        for (final m in r['rows'] as List) {
          if (m is Map) progressRows.add(Map<String, dynamic>.from(m));
        }
      }
    }
    if (courseRow == null) return null;
    final course = Course.fromMap(courseRow);
    final progress = <String, LessonProgress>{
      for (final m in progressRows)
        if (m['lesson_id'] is String)
          m['lesson_id'] as String: LessonProgress.fromMap(m),
    };
    final sectionsRaw = (courseRow['course_sections'] as List?) ?? const [];
    final seenVideos = <String>{};
    String? videoKey(String? u) {
      if (u == null || u.trim().isEmpty) return null;
      final m = RegExp(r'(?:[?&]v=|youtu\.be/|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})')
          .firstMatch(u);
      return m?.group(1) ?? u.trim();
    }

    final sections = <CourseSection>[];
    for (final e in sectionsRaw) {
      if (e is! Map) continue;
      final sec = CourseSection.fromMap(Map<String, dynamic>.from(e));
      sections.add(CourseSection(
        id: sec.id,
        courseId: sec.courseId,
        title: sec.title,
        sortOrder: sec.sortOrder,
        lessons: [
          for (final l in sec.lessons)
            if (!l.isHidden &&
                (videoKey(l.mediaUrl) == null ||
                    seenVideos.add(videoKey(l.mediaUrl)!)))
              l.copyWith(
                completed: progress[l.id]?.completed ?? false,
                positionSeconds: progress[l.id]?.positionSeconds ?? 0,
                accessible: (enrolled || l.isFreePreview) &&
                    !(l.availability == 'date' &&
                        l.availableAt != null &&
                        l.availableAt!.isAfter(DateTime.now())),
              ),
        ],
      ));
    }
    sections.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return CourseDetails(
      course: course,
      sections: sections,
      enrolled: enrolled,
      progress: progress,
    );
  }

  // ---------- favorites & reviews (doc 20) ----------

  static Future<void> setFavorite(String courseId, bool favorite) async {
    invalidateList();
    if (favorite) {
      final saved = await _c.from('favorites').upsert({
        'user_id': _uid,
        'course_id': courseId,
        'tenant_id': TenantContext.id,
      }).select('course_id');
      // A refused upsert that lands as an UPDATE is zero rows and no error, so
      // the heart would stay red with nothing on the server, and the course
      // would be missing from favourites on the next open.
      if (saved.isEmpty) throw Exception('favorite not saved');
    } else {
      await _c
          .from('favorites')
          .delete()
          .eq('user_id', _uid)
          .eq('course_id', courseId);
    }
  }

  /// Favorite courses, newest favorite first.
  static Future<List<Course>> fetchFavoriteCourses() async {
    final rows = await _c
        .from('favorites')
        .select('*, courses(*)')
        .eq('user_id', _uid)
        .eq('tenant_id', TenantContext.id)
        .order('created_at', ascending: false);
    final courses = <Course>[];
    final saveRows = <Map<String, dynamic>>[];
    for (final m in rows) {
      final c = m['courses'];
      if (c == null) continue;
      final map = Map<String, dynamic>.from(c as Map);
      saveRows.add(map);
      courses.add(Course.fromMap(map).withSocial(isFavorite: true));
    }
    DiskCache.save('favorites', saveRows);
    return _mergeSocial(courses);
  }

  static Future<List<CourseReview>> fetchReviews(String courseId) async {
    final rows = await _c
        .from('course_reviews')
        .select('*, profiles(full_name)')
        .eq('course_id', courseId)
        .order('created_at', ascending: false)
        .limit(50);
    DiskCache.save('reviews_$courseId', [
      for (final m in rows) Map<String, dynamic>.from(m as Map),
    ]);
    return rows
        .map((m) => CourseReview.fromMap(m, viewerId: _uid))
        .toList();
  }

  /// The device copy of one course's reviews.
  static Future<List<CourseReview>> savedReviews(String courseId) async {
    final rows = await DiskCache.load('reviews_$courseId');
    if (rows.isEmpty) return const [];
    try {
      return [for (final m in rows) CourseReview.fromMap(m, viewerId: _uid)];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> upsertReview(
      String courseId, int rating, String body) async {
    final saved = await _c.from('course_reviews').upsert({
      'user_id': _uid,
      'course_id': courseId,
      'tenant_id': TenantContext.id,
      'rating': rating,
      'body': body.trim(),
      'updated_at': DateTime.now().toIso8601String(),
    }, onConflict: 'user_id,course_id').select('course_id');
    // Zero rows and no error is what a refused UPDATE looks like, so the
    // dialog would close as if the review had been saved.
    if (saved.isEmpty) throw Exception('review_not_saved');
  }

  /// Self-enroll into a free, published course (RLS enforces both).
  static Future<void> enroll(String courseId) async {
    invalidateList();
    await _c.from('enrollments').insert({
      'user_id': _uid,
      'course_id': courseId,
      'source': 'self',
      'tenant_id': TenantContext.id,
    });
  }

  /// Save watch position and/or completion for a lesson.
  static Future<void> saveProgress(
    String lessonId, {
    int? positionSeconds,
    bool? completed,
    int? watchedSeconds,
  }) async {
    _mine = null;
    ScopedCache.invalidateAll();
    final row = {
      'user_id': _uid,
      'lesson_id': lessonId,
      if (positionSeconds != null) 'position_seconds': positionSeconds,
      if (completed != null) 'completed': completed,
      if (completed == true) 'completed_at': DateTime.now().toIso8601String(),
      'last_viewed_at': DateTime.now().toIso8601String(),
    };
    if (completed == true && watchedSeconds == null) {
      // Non-video lessons: completion goes through the server (security SQL).
      try {
        await _c.rpc('complete_lesson', params: {'p_lesson': lessonId});
        return;
      } catch (e) {
        final m = '$e';
        final missing = m.contains('PGRST202') ||
            m.contains('Could not find') ||
            m.contains('42883');
        if (!missing) rethrow;
      }
    }
    if (watchedSeconds != null) {
      List<dynamic>? saved;
      try {
        saved = await _c
            .from('lesson_progress')
            .upsert({...row, 'watched_seconds': watchedSeconds})
            .select('lesson_id');
      } catch (e) {
        // Server rejected completion: not watched enough. Anything else
        // (e.g. SQL 21 not run yet) falls back to the plain save.
        if (e.toString().contains('watch_required')) rethrow;
      }
      if (saved != null) {
        // A refused write comes back as no rows and no error, and the lesson
        // screen would then say the lesson is done while the course progress
        // never moved - and the certificate that needs 100% never issues.
        if (saved.isEmpty) throw Exception('progress_not_saved');
        return;
      }
    }
    final plain = await _c
        .from('lesson_progress')
        .upsert(row)
        .select('lesson_id');
    if (plain.isEmpty) throw Exception('progress_not_saved');
  }

  /// Most recently viewed enrolled lesson, for the home "continue" card.
  static Future<ContinueItem?> fetchContinueLearning() async {
    final rows = await _c
        .from('lesson_progress')
        .select('*, lessons(*, courses(*))')
        .eq('user_id', _uid)
        .order('last_viewed_at', ascending: false)
        .limit(5);
    for (final m in rows) {
      if (m['completed'] == true) continue;
      final lessonMap = m['lessons'];
      if (lessonMap == null) continue;
      final lesson = Lesson.fromMap(Map<String, dynamic>.from(lessonMap as Map));
      final courseMap = lessonMap['courses'];
      if (courseMap == null) continue;
      return ContinueItem(
        lesson: lesson,
        course: Course.fromMap(Map<String, dynamic>.from(courseMap as Map)),
        positionSeconds: (m['position_seconds'] as num?)?.toInt() ?? 0,
      );
    }
    return null;
  }
}

class CourseDetails {
  CourseDetails({
    required this.course,
    required this.sections,
    required this.enrolled,
    required this.progress,
  });

  final Course course;
  final List<CourseSection> sections;
  final bool enrolled;
  final Map<String, LessonProgress> progress;

  /// All lessons in display order: sectioned first, sectionless last.
  List<Lesson> get orderedLessons {
    final list = <Lesson>[];
    for (final s in sections) {
      list.addAll(s.lessons);
    }
    return list;
  }

  int get completedCount => orderedLessons.where((l) => l.completed).length;

  int get totalLessons => orderedLessons.length;

  int get percent =>
      totalLessons == 0 ? 0 : (100 * completedCount / totalLessons).round();

  /// The lesson "continue" should open: first incomplete accessible lesson.
  Lesson? get continueLesson {
    for (final l in orderedLessons) {
      if (!l.completed && l.accessible) return l;
    }
    return null;
  }
}
