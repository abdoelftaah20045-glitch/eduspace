import '../../core/net_stats.dart';
import '../../core/scoped_cache.dart';
import 'dart:math' as math;
import '../../core/cached_avatar.dart';
import '../../core/maintenance.dart';
import 'price_view.dart';
import 'package:flutter/material.dart';
import '../../core/pressable.dart';

import '../../core/l10n.dart';
import '../../core/search_norm.dart';
import '../../core/remote_ui.dart';
import '../../core/paid_courses.dart';
import '../../core/widgets.dart';
import 'course_details_screen.dart';
import '../admin/import_job.dart';
import 'data/course_models.dart';
import 'data/courses_repo.dart';

/// Courses tab: search, category chips, filters, continue strip, catalog.
class CoursesScreen extends StatefulWidget {
  const CoursesScreen({super.key});

  /// Bumped when the Courses tab is opened: new order, no reload.
  static final ValueNotifier<int> reshuffle = ValueNotifier(0);

  /// Courses already loaded by Home: the tab opens filled, no spinner.
  static List<Course> cache = const [];
  static bool _hooked = false;

  @override
  State<CoursesScreen> createState() => _CoursesScreenState();
}

class _CoursesScreenState extends State<CoursesScreen> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  List<Course>? _courses;
  Map<String, Course> _mine = {};
  String? _error;
  String _category = '';
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(() {
      if (_searchFocus.hasFocus) {
        _searchController.selection =
            TextSelection.collapsed(offset: _searchController.text.length);
      }
    });
    if (!CoursesScreen._hooked) {
      CoursesScreen._hooked = true;
      ScopedCache.onClear(() => CoursesScreen.cache = const []);
    }
    if (CoursesScreen.cache.isNotEmpty) _courses = _mixed(CoursesScreen.cache);
    // The device copy shows the list straight away on a cold start; the live
    // list replaces it when it lands.
    if (_courses == null || _courses!.isEmpty) {
      CoursesRepository.savedCourses().then((saved) {
        if (!mounted || saved.isEmpty) return;
        if (_courses != null && _courses!.isNotEmpty) return;
        setState(() => _courses = _mixed(saved));
      }).catchError((_) {});
    }
    _load();
    ImportJob.courseTick.addListener(_load);
    CoursesScreen.reshuffle.addListener(_reshuffleNow);
  }

  @override
  void dispose() {
    ImportJob.courseTick.removeListener(_load);
    CoursesScreen.reshuffle.removeListener(_reshuffleNow);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // One random order per app session so the list does not jump around, but
  // new imports of one subject never pile up at the top.
  int _seed = DateTime.now().millisecondsSinceEpoch;

  void _reshuffleNow() {
    if (!mounted) return;
    setState(() {
      _seed = DateTime.now().microsecondsSinceEpoch;
      final c = _courses;
      if (c != null) _courses = _mixed(c);
    });
  }

  List<Course> _mixed(List<Course> list) {
    final groups = <String, List<Course>>{};
    for (final c in list) {
      groups.putIfAbsent((c.field ?? '').trim(), () => []).add(c);
    }
    final rnd = math.Random(_seed);
    final keys = groups.keys.toList()..sort();
    keys.shuffle(rnd);
    for (final g in groups.values) {
      g.shuffle(rnd);
    }
    final out = <Course>[];
    var more = true;
    for (var i = 0; more; i++) {
      more = false;
      for (final k in keys) {
        final g = groups[k]!;
        if (i < g.length) {
          out.add(g[i]);
          more = true;
        }
      }
    }
    return out;
  }

  int _shown = 20;

  bool _full = false;

  // First paint needs only the newest rows; the whole list is fetched once,
  // when the user searches, filters or scrolls past what is loaded.
  void _ensureFull() {
    if (_full) return;
    _full = true;
    _load();
  }

  Future<void> _load() => NetStats.scope('courses', _loadZ);

  Future<void> _loadZ() async {
    try {
      // The list and the student's own progress are independent: start both
      // together. A failure of the progress call never hides the list.
      final rawF = CoursesRepository.fetchCourses(limit: _full ? 1000 : 150);
      final mineF =
          CoursesRepository.fetchMyCourses().catchError((_) => <Course>[]);
      final raw = await rawF;
      CoursesScreen.cache = raw;
      final courses = _mixed(raw);
      try {
        final mine = await mineF;
        _mine = {for (final c in mine) c.id: c};
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _courses = courses;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'load');
    }
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'courses', child: Builder(builder: _mtBuild));

  Course _merged(Course c) {
    final m = _mine[c.id];
    if (m == null) return c;
    return Course(
      id: c.id,
      title: c.title,
      description: c.description,
      coverUrl: c.coverUrl,
      field: c.field,
      level: c.level,
      instructorName: c.instructorName,
      language: c.language,
      hours: c.hours,
      price: c.price,
      currency: c.currency,
      status: c.status,
      isEnrolled: true,
      progressPercent: m.progressPercent,
      isFavorite: c.isFavorite,
      ratingAvg: c.ratingAvg,
      ratingCount: c.ratingCount,
      discountPercent: c.discountPercent,
      discountStartsAt: c.discountStartsAt,
      discountEndsAt: c.discountEndsAt,
    );
  }

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('tab_courses'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: _buildBody(s),
    );
  }

  Widget _chip(String label, bool on, VoidCallback tap) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: on,
        onSelected: (_) => tap(),
        showCheckmark: false,
        selectedColor: scheme.primary,
        labelStyle: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 13,
            color: on ? scheme.onPrimary : null),
      ),
    );
  }

  Widget _buildBody(S s) {
    final haveRows = _courses != null && _courses!.isNotEmpty;
    if (_error != null && !haveRows) {
      // A failed load used to leave the tab on a bare error line with no way
      // back; give it a retry button.
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(s.t('generic_error')),
          const SizedBox(height: 8),
          TextButton(onPressed: _load, child: Text(s.t('retry'))),
        ]),
      );
    }
    final all = _courses;
    if (all == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final theme = Theme.of(context);
    if (!_full &&
        (_searchController.text.trim().isNotEmpty ||
            _category.isNotEmpty ||
            _filter != 'all')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensureFull();
      });
    }
    final merged = all.map(_merged).toList();
    final cats = <String>{
      for (final c in merged)
        if ((c.field ?? '').trim().isNotEmpty) c.field!.trim()
    }.toList();
    final typed = _searchController.text;
    final cross = crossLangQueries(typed);
    bool hits(Course c) {
      if (matchesSearch(typed, [c.title, c.instructorName, c.field, c.description])) {
        return true;
      }
      if (cross.length <= 1) return false;
      // An Arabic subject word also finds the English one, and vice versa.
      final hay = normSearch('${c.title} ${c.instructorName ?? ''} '
          '${c.field ?? ''} ${c.description ?? ''}');
      return cross.any(hay.contains);
    }

    var list = merged.where((c) {
      if (!hits(c)) return false;
      if (_category.isNotEmpty && (c.field ?? '').trim() != _category) {
        return false;
      }
      if (_filter == 'free') return c.isFree || !PaidCourses.enabled.value;
      if (_filter == 'progress') {
        return c.isEnrolled && (c.progressPercent ?? 0) < 100;
      }
      if (_filter.startsWith('lvl_')) return c.level == _filter.substring(4);
      if (_filter.startsWith('lang_')) return c.language == _filter.substring(5);
      return true;
    }).toList();
    final cont = merged
        .where((c) => c.isEnrolled && (c.progressPercent ?? 0) < 100)
        .toList();
    return RefreshIndicator(
      onRefresh: () {
        _seed = DateTime.now().microsecondsSinceEpoch;
        CoursesRepository.invalidateList();
        _shown = 20;
        return _load();
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.axis == Axis.vertical &&
              n.metrics.extentAfter < 900 &&
              _shown < list.length) {
            setState(() => _shown += 20);
          } else if (n.metrics.axis == Axis.vertical &&
              n.metrics.extentAfter < 900 &&
              !_full &&
              all.length >= 140) {
            _ensureFull();
          }
          return false;
        },
        child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // Rows came from the copy saved on the device: say so, retry on tap.
          if (_error != null) SavedCopyBar(onRetry: _load),
          if (RemoteUi.visible('courses.search'))
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocus,
              textDirection: dirOfText(_searchController.text, Directionality.of(context)),
              textAlign: TextAlign.start,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: s.t('search_courses'),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        }),
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: .6),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: BorderSide.none),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          if (cats.isNotEmpty && RemoteUi.visible('courses.categories'))
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                cacheExtent: 2400,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                children: [
                  _chip(s.t('cat_all'), _category.isEmpty,
                      () => setState(() => _category = '')),
                  for (final c in cats)
                    _chip(c, _category == c, () => setState(() => _category = c)),
                ],
              ),
            ),
          if (RemoteUi.visible('courses.filters'))
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              cacheExtent: 2400,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              children: [
                _chip(s.t('cat_all'), _filter == 'all',
                    () => setState(() => _filter = 'all')),
                _chip(s.t('free'), _filter == 'free',
                    () => setState(() => _filter = 'free')),
                _chip(s.t('cat_in_progress'), _filter == 'progress',
                    () => setState(() => _filter = 'progress')),
                for (final l in const ['beginner', 'intermediate', 'advanced'])
                  _chip(s.t('level_$l'), _filter == 'lvl_$l',
                      () => setState(() => _filter = 'lvl_$l')),
                _chip(s.t('lang_arabic'), _filter == 'lang_ar',
                    () => setState(() => _filter = 'lang_ar')),
                _chip(s.t('lang_english'), _filter == 'lang_en',
                    () => setState(() => _filter = 'lang_en')),
              ],
            ),
          ),
          if (cont.isNotEmpty && RemoteUi.visible('courses.continue') && _filter == 'all' && _category.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
              child: Text(s.t('continue_learning'),
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800)),
            ),
            SizedBox(
              height: 128,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                cacheExtent: 2400,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                itemCount: cont.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _ContinueTile(course: cont[i]),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: Text('${s.t('cat_results')} (${list.length})',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                  child: Text(typed.trim().isEmpty
                      ? s.t('no_courses')
                      : s.t('lib_no_results'))),
            ),
          for (var i = 0; i < list.length && i < _shown; i++)
            FadeSlideIn(
              delay: Duration(milliseconds: 40 * (i < 8 ? i : 8)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: CourseCard(course: list[i]),
              ),
            ),
        ],
      ),
      ),
    );
  }
}

class _ContinueTile extends StatelessWidget {
  const _ContinueTile({required this.course});
  final Course course;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = (course.progressPercent ?? 0) / 100;
    return PressScale(
      child: SizedBox(
        width: 250,
        child: Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CourseDetailsScreen(courseId: course.id))),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(course.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  Row(children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(value: p, minHeight: 6),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('${course.progressPercent ?? 0}%',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(fontWeight: FontWeight.w700)),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One course in a list (Coursera style: thumbnail left, details right).
class CourseCard extends StatelessWidget {
  const CourseCard({super.key, required this.course});

  final Course course;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final palette =
        _catalogPalette[course.title.hashCode.abs() % _catalogPalette.length];
    return PressScale(
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.only(bottom: 12),
        elevation: 1,
        child: InkWell(
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => CourseDetailsScreen(courseId: course.id),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 112,
                  child: Stack(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: course.coverUrl != null &&
                                course.coverUrl!.isNotEmpty
                            ? CachedImage(course.coverUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) =>
                                    _Thumb(color: palette))
                            : _Thumb(color: palette),
                      ),
                    ),
                    PositionedDirectional(
                      top: 2,
                      end: 2,
                      child: _FavoriteButton(
                          courseId: course.id, initial: course.isFavorite),
                    ),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ((course.field ?? '').isNotEmpty)
                        Text(course.field!.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 10.5,
                                letterSpacing: .6,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary)),
                      const SizedBox(height: 2),
                      Text(course.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      if ((course.instructorName ?? '').isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(course.instructorName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall),
                      ],
                      if (course.ratingCount > 0) ...[
                        const SizedBox(height: 4),
                        Row(children: [
                          Text(course.ratingAvg!.toStringAsFixed(1),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 12.5)),
                          const SizedBox(width: 2),
                          const Icon(Icons.star_rounded,
                              size: 15, color: Color(0xFFF29900)),
                          Text(' (${course.ratingCount})',
                              style: theme.textTheme.bodySmall),
                        ]),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (course.level != null) s.t('level_${course.level}'),
                          if (course.hours != null && course.hours! > 0)
                            '${course.hours} ${s.t('hours')}',
                        ].join(' \u00b7 '),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      if (course.isEnrolled && course.progressPercent != null)
                        Row(children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: course.progressPercent! / 100,
                                minHeight: 6,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('${course.progressPercent}%',
                              style: theme.textTheme.bodySmall),
                        ])
                      else
                        ValueListenableBuilder<bool>(
                          valueListenable: PaidCourses.enabled,
                          builder: (_, paid, __) {
                            final showPrice = paid && !course.isFree;
                            if (showPrice && course.hasDiscount) {
                              return PriceView(course: course, size: 14);
                            }
                            return Text(
                              showPrice
                                  ? '${course.price.toStringAsFixed(0)} ${course.currency}'
                                  : s.t('free'),
                              style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: showPrice
                                      ? null
                                      : const Color(0xFF2E9E5B)),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: color.withValues(alpha: .18),
      child: Center(child: Icon(Icons.menu_book_rounded, color: color, size: 36)),
    );
  }
}

const _catalogPalette = <Color>[
  Color(0xFF2196F3),
  Color(0xFF7C4DFF),
  Color(0xFFFF7043),
  Color(0xFF2E9E5B),
  Color(0xFFF29900),
];

/// Small heart toggle that keeps its own optimistic state.
class _FavoriteButton extends StatefulWidget {
  const _FavoriteButton({required this.courseId, required this.initial});

  final String courseId;
  final bool initial;

  @override
  State<_FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<_FavoriteButton> {
  late bool _fav = widget.initial;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black38,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () async {
          setState(() => _fav = !_fav);
          try {
            await CoursesRepository.setFavorite(widget.courseId, _fav);
          } catch (_) {
            if (mounted) setState(() => _fav = !_fav);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            _fav ? Icons.favorite : Icons.favorite_border,
            color: _fav ? Colors.redAccent : Colors.white,
            size: 20,
          ),
        ),
      ),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.menu_book, size: 48)),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
