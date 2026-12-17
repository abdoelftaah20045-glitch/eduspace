import '../../core/net_stats.dart';
import 'package:flutter/material.dart';

import '../../core/cached_avatar.dart';
import '../../core/in_app_player.dart';
import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import '../certificates/my_certificates_screen.dart';
import '../courses/course_details_screen.dart';
import '../courses/courses_screen.dart';
import '../courses/data/course_models.dart';
import '../courses/data/courses_repo.dart';
import '../exams/exams_screen.dart';
import '../library/library_screen.dart';
import '../lives/lives_screen.dart';
import '../qbank/question_bank_screen.dart';
import '../schedule/schedule_screen.dart';
import '../support/support_screen.dart';
import 'hero_banner.dart';
import 'dart:math' as math;

/// Where a block or tile can lead. Stored as text so admins can set it.
/// 'screen:courses' | 'screen:lives' | ... | 'course:<id>' | 'https://...'
const homeScreenLinks = <String, String>{
  'courses': 'الكورسات',
  'lives': 'اللايفات',
  'exams': 'الامتحانات',
  'library': 'المكتبة',
  'qbank': 'بنك الأسئلة',
  'schedule': 'الجدول',
  'certs': 'الشهادات',
  'support': 'الدعم',
};

Future<void> openHomeLink(BuildContext context, String? link) async {
  final l = (link ?? '').trim();
  if (l.isEmpty) return;
  Widget? page;
  if (l.startsWith('course:')) {
    page = CourseDetailsScreen(courseId: l.substring(7));
  } else if (l.startsWith('screen:')) {
    switch (l.substring(7)) {
      case 'courses':
        page = const CoursesScreen();
      case 'lives':
        page = const LivesScreen();
      case 'exams':
        page = const ExamsScreen();
      case 'library':
        page = const LibraryScreen();
      case 'qbank':
        page = const QuestionBankScreen();
      case 'schedule':
        page = const ScheduleScreen();
      case 'certs':
        page = const MyCertificatesScreen();
      case 'support':
        page = const SupportScreen();
    }
  } else if (l.startsWith('teacher:')) {
    final name = l.substring(8).trim().toLowerCase();
    for (final c in CoursesScreen.cache) {
      if ((c.instructorName ?? '').trim().toLowerCase() == name) {
        page = CourseDetailsScreen(courseId: c.id);
        break;
      }
    }
    // That cache stays empty until the courses tab has been opened once, so a
    // teacher tile tapped on a cold start used to do nothing at all.
    if (page == null) {
      try {
        for (final c in await CoursesRepository.fetchCourses(limit: 300)) {
          if ((c.instructorName ?? '').trim().toLowerCase() == name) {
            page = CourseDetailsScreen(courseId: c.id);
            break;
          }
        }
      } catch (_) {}
      page ??= const CoursesScreen();
    }
  } else if (l.startsWith('http')) {
    // Inside the app, like every other link: no browser tab.
    if (context.mounted) {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => InAppPlayerScreen(url: l, title: '')));
    }
    return;
  }
  if (page != null && context.mounted) {
    final p = page;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => p));
  }
}

/// Renders one admin-defined Home block (see AdminHomeBuilderScreen).
class HomeBlock extends StatefulWidget {
  const HomeBlock({super.key, required this.block});
  final Map<String, dynamic> block;

  @override
  State<HomeBlock> createState() => _HomeBlockState();
}

/// Course ids each Home section showed last time, so the next open rotates
/// them out and brings other courses forward.
final Map<String, Set<String>> homeLastShown = {};

/// Bumped by Home whenever its sections should draw new items (app open, pull
/// to refresh, coming back to the tab). The custom blocks added in the admin
/// builder carry it in their key, so they rotate with the built-in sections
/// instead of keeping the pick they made the first time they were built.
int homeRotateGen = 0;

List<Course>? _allCourses;
DateTime? _allCoursesAt;

class _HomeBlockState extends State<HomeBlock> {
  List<Course>? _courses = _allCourses;

  String get _type => '${widget.block['type'] ?? ''}';

  @override
  void initState() {
    super.initState();
    if (_type == 'chips') _loadChips();
    if (_type == 'courses' || _type == 'picked' || _type == 'teacher' || _type == 'categories' || _type == 'numbered' || _type == 'chips' || _type == 'hero') _fetch();
  }

  Future<void> _fetch() => NetStats.scope('home_blocks', _fetchZ);

  Future<void> _fetchZ() async {
    final fresh = _allCoursesAt != null &&
        DateTime.now().difference(_allCoursesAt!).inSeconds < 60;
    if (fresh && _allCourses != null) return;
    try {
      final rows = await CoursesRepository.fetchCourses(limit: 150);
      _allCourses = rows.where((c) => c.status == 'published').toList();
      _allCoursesAt = DateTime.now();
      if (mounted) setState(() => _courses = _allCourses);
    } catch (_) {
      if (mounted && _courses == null) setState(() => _courses = const []);
    }
  }

  Widget _title(BuildContext context, String t) {
    if (t.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(t,
          style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Theme.of(context).colorScheme.onSurface)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.block;
    final tk = '${b['tkey'] ?? ''}';
    final title = tk.isNotEmpty ? S.of(context).t(tk) : '${b['title'] ?? ''}';
    switch (_type) {
      case 'hero':
        return _hero(context);
      case 'banner':
        return _banner(context, b);
      case 'tiles':
        return _tiles(context, b, title);
      case 'courses':
        return _coursesBlock(context, b, title);
      case 'picked':
        return _coursesBlock(context, b, title);
      case 'teacher':
        return _teacherBlock(context, b, title);
      case 'categories':
        return _categories(context, b, title);
      case 'chips':
        return _chips(context);
      case 'numbered':
        return _numbered(context, b, title);
      case 'text':
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _title(context, title),
            if ('${b['body'] ?? ''}'.isNotEmpty) Text('${b['body']}'),
          ]),
        );
    }
    return const SizedBox.shrink();
  }

  Widget _hero(BuildContext context) {
    final source = RemoteUi.homeBlocksSet ? RemoteUi.homeBlocks : defaultHomeBlocks;
    final slides = <HeroSlide>[];
    for (final x in source) {
      if (x['type'] == 'banner' && x['enabled'] != false && '${x['image'] ?? ''}'.isNotEmpty) {
        slides.add(HeroSlide(
            title: '${x['title'] ?? ''}',
            image: '${x['image']}',
            onTap: () => openHomeLink(context, '${x['link'] ?? ''}')));
      }
    }
    return _HeroVideos(fixed: slides);
  }

  Widget _teacherBlock(BuildContext context, Map<String, dynamic> b, String title) {
    final name = '${b['teacher'] ?? ''}'.trim();
    final all = _courses;
    if (name.isEmpty || all == null) return const SizedBox.shrink();
    final mine = [
      for (final c in all)
        if ((c.instructorName ?? '').trim().toLowerCase() == name.toLowerCase()) c
    ];
    if (mine.isEmpty) return const SizedBox.shrink();
    final photo = mine.map((c) => c.instructorPhotoUrl ?? '').firstWhere((u) => u.startsWith('http'), orElse: () => '');
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, title),
        Row(children: [
          ClipOval(
            child: photo.isNotEmpty
                ? CachedImage(photo,
                    width: 56,
                    height: 56,
                    cacheWidth: 200,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(width: 56, height: 56, color: scheme.primaryContainer))
                : Container(width: 56, height: 56, color: scheme.primaryContainer),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              if ('${b['body'] ?? ''}'.isNotEmpty)
                Text('${b['body']}', maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        _coursesBlock(context, {
          'type': 'picked',
          'style': 'row',
          'title': '',
          'course_ids': [for (final c in mine) c.id],
          'rows': 20,
        }, ''),
      ]),
    );
  }

  Widget _banner(BuildContext context, Map<String, dynamic> b) {
    final img = '${b['image'] ?? ''}';
    final t = '${b['title'] ?? ''}';
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => openHomeLink(context, '${b['link'] ?? ''}'),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 16 / 7,
            child: Stack(fit: StackFit.expand, children: [
              if (img.isNotEmpty)
                CachedImage(img,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    errorBuilder: (_, __, ___) =>
                        Container(color: scheme.primaryContainer))
              else
                Container(
                    decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [
                  scheme.primary,
                  scheme.primary.withValues(alpha: .6)
                ]))),
              if (t.isNotEmpty)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 12,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                    Text(t,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            shadows: [Shadow(blurRadius: 6, color: Colors.black87)])),
                    if ('${b['body'] ?? ''}'.isNotEmpty)
                      Text('${b['body']}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              shadows: [Shadow(blurRadius: 6, color: Colors.black87)])),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _tiles(BuildContext context, Map<String, dynamic> b, String title) {
    final items = [
      for (final e in (b['items'] as List? ?? const []))
        if (e is Map) Map<String, dynamic>.from(e),
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, title),
        Wrap(
          spacing: 10,
          runSpacing: 12,
          children: [
            for (final it in items)
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => openHomeLink(context, '${it['link'] ?? ''}'),
                child: SizedBox(
                  width: 76,
                  child: Column(children: [
                    Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: _tileIcon('${it['icon'] ?? ''}'),
                    ),
                    const SizedBox(height: 8),
                    Text('${it['label'] ?? ''}',
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5)),
                  ]),
                ),
              ),
          ],
        ),
      ]),
    );
  }

  Widget _tileIcon(String v) {
    if (v.startsWith('http')) {
      return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: CachedImage(v,
              width: 34,
              height: 34,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink()));
    }
    return Text(v.isEmpty ? '⭐' : v, style: const TextStyle(fontSize: 26));
  }

  final Map<String, List<Course>> _memo = {};

  /// Same result while this block stays on screen (no flicker on rebuilds);
  /// a new Home open/refresh makes a new state and so a new shuffle.
  List<Course> _pick(Map<String, dynamic> b) {
    final key = '${b['id']}|${b['rows']}|${b['source']}|${b['type']}|${_courses?.length}';
    return _memo[key] ??= _pickNow(b);
  }

  List<Course> _pickNow(Map<String, dynamic> b) {
    var list = List<Course>.of(_courses ?? const []);
    if ('${b['type']}' == 'picked' || '${b['source']}' == 'picked') {
      final ids = [for (final x in (b['course_ids'] as List? ?? const [])) '$x'];
      final byId = {for (final c in list) c.id: c};
      return [for (final id in ids) if (byId[id] != null) byId[id]!];
    }
    final src = '${b['source'] ?? 'latest'}';
    if (src == 'free') {
      list = list.where((c) => c.price <= 0).toList();
    } else if (src == 'category') {
      final cat = '${b['category'] ?? ''}'.trim();
      list = list.where((c) => (c.field ?? '').trim() == cat).toList();
    } else if (src == 'rated') {
      list.sort((a, c) => (c.ratingAvg ?? 0).compareTo(a.ratingAvg ?? 0));
    }
    final n = (b['rows'] is num) ? (b['rows'] as num).toInt() : 6;
    final lastKey = '${b['id']}';
    if (src == 'latest' || src == 'free' || src == 'rated') {
      // Relevant but always moving: draw from a LARGE top pool (8x the rows,
      // at least 80), courses NOT shown last time first, then the rest.
      final poolN = (n * 8).clamp(80, 400);
      final pool = list.take(poolN).toList();
      final last = homeLastShown[lastKey] ?? const <String>{};
      final fresh = pool.where((c) => !last.contains(c.id)).toList()..shuffle(math.Random());
      final stale = pool.where((c) => last.contains(c.id)).toList()..shuffle(math.Random());
      list = [...fresh, ...stale];
    }
    if (src != 'category') {
      // Mix categories: round-robin by category, keeping the section's own
      // ranking inside each category (best of each category first).
      final groups = <String, List<Course>>{};
      for (final c in list) {
        groups.putIfAbsent((c.field ?? '').trim(), () => []).add(c);
      }
      final mixed = <Course>[];
      for (var i = 0; mixed.length < list.length; i++) {
        var any = false;
        for (final g in groups.values) {
          if (i < g.length) {
            mixed.add(g[i]);
            any = true;
          }
        }
        if (!any) break;
      }
      list = mixed;
    }
    final res = list.take(n.clamp(1, 500)).toList();
    homeLastShown[lastKey] = {for (final c in res) c.id};
    return res;
  }

  Widget _coursesBlock(
      BuildContext context, Map<String, dynamic> b, String title) {
    if (_courses == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title(context, title),
          SizedBox(
            height: 150,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (var i = 0; i < 3; i++) _skeleton(context),
            ]),
          ),
        ]),
      );
    }
    final list = _pick(b);
    if (list.isEmpty) return const SizedBox.shrink();
    final style = '${b['style'] ?? 'row'}';
    Widget body;
    if (style == 'grid') {
      body = GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.82,
        children: [for (final c in list) _card(context, c)],
      );
    } else if (style == 'list') {
      body = Column(children: [
        for (final c in list)
          Card(
            child: ListTile(
              leading: SizedBox(
                width: 64,
                child: _cover(context, c),
              ),
              title: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(c.price <= 0
                  ? S.of(context).t('free')
                  : '${c.price.toStringAsFixed(0)} ${c.currency}'),
              onTap: () => openHomeLink(context, 'course:${c.id}'),
            ),
          ),
      ]);
    } else {
      body = SizedBox(
        height: 206,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => SizedBox(width: 190, child: _card(context, list[i])),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, title),
        body,
      ]),
    );
  }

  Widget _skeleton(BuildContext context) => Container(
        width: 190,
        margin: const EdgeInsetsDirectional.only(end: 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
      );

  Widget _cover(BuildContext context, Course c) {
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        color: scheme.surfaceContainerHighest,
        child: (c.coverUrl ?? '').isNotEmpty
            ? CachedImage(c.coverUrl!,
                fit: BoxFit.cover,
                width: double.infinity,
                errorBuilder: (_, __, ___) => const SizedBox.shrink())
            : null,
      ),
    );
  }

  Widget _card(BuildContext context, Course c) {
    final scheme = Theme.of(context).colorScheme;
    final s = S.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => openHomeLink(context, 'course:${c.id}'),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _cover(context, c),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              const SizedBox(height: 2),
              Text(
                  c.price <= 0
                      ? s.t('free')
                      : '${c.price.toStringAsFixed(0)} ${c.currency}',
                  style: TextStyle(color: scheme.primary, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _categories(
      BuildContext context, Map<String, dynamic> b, String title) {
    final counts = <String, int>{};
    for (final c in _courses ?? const <Course>[]) {
      final f = (c.field ?? '').trim();
      if (f.isNotEmpty) counts[f] = (counts[f] ?? 0) + 1;
    }
    if (counts.isEmpty) return const SizedBox.shrink();
    final names = counts.keys.toList()
      ..sort((a, c) => counts[c]!.compareTo(counts[a]!));
    final n = (b['rows'] is num) ? (b['rows'] as num).toInt() : 8;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, title),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final name in names.take(n.clamp(1, 40)))
            ActionChip(
              backgroundColor: scheme.primaryContainer,
              side: BorderSide.none,
              labelStyle: TextStyle(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w700,
                  fontSize: 13),
              label: Text('$name  \u00b7  ${counts[name]}'),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const CoursesScreen())),
            ),
        ]),
      ]),
    );
  }

  /// Every category that has courses (published, or drafts the admin sees),
  /// by how many each has. Not limited to published courses or the newest
  /// ones, so one nursing-only published list cannot hide the rest.
  static List<String>? _chipNames;
  bool _chipsLoading = false;

  Future<void> _loadChips() => NetStats.scope('home_chips', _loadChipsZ);

  Future<void> _loadChipsZ() async {
    if (_chipsLoading) return;
    _chipsLoading = true;
    try {
      final fr = await CoursesRepository.facets();
      final cnt = <String, int>{};
      for (final m in fr as List) {
        final f = '${(m as Map)['field'] ?? ''}'.trim();
        if (f.isNotEmpty) cnt[f] = (cnt[f] ?? 0) + ((m['n'] as num?)?.toInt() ?? 1);
      }
      _chipNames = cnt.keys.toList()..sort((a, c) => cnt[c]!.compareTo(cnt[a]!));
      if (mounted) setState(() {});
    } catch (_) {}
    _chipsLoading = false;
  }

  Widget _chips(BuildContext context) {
    final counts = <String, int>{};
    for (final c in _courses ?? const <Course>[]) {
      final f = (c.field ?? '').trim();
      if (f.isNotEmpty) counts[f] = (counts[f] ?? 0) + 1;
    }
    final names = _chipNames ??
        (counts.keys.toList()..sort((a, c) => counts[c]!.compareTo(counts[a]!)));
    if (names.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SizedBox(
        height: 40,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final n in names)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ActionChip(
                label: Text(n),
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const CoursesScreen())),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _numbered(BuildContext context, Map<String, dynamic> b, String title) {
    final list = _pick({...b, 'rows': b['rows'] ?? 10});
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, title),
        SizedBox(
          height: 190,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            scrollCacheExtent: const ScrollCacheExtent.pixels(2400),
            itemCount: list.length,
            padding: const EdgeInsetsDirectional.only(end: 16),
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => SizedBox(
              width: 160,
              child: _card(context, list[i]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// These three blocks are real Home sections now (home.best / home.new_list /
/// home.free in the admin layout), so they are ordered like every other section.
const kHomeSectionBlockIds = {'d_best', 'd_new', 'd_free'};

/// The saved (or default) config of one of those blocks; null when the admin
/// removed or disabled it in the block builder.
Map<String, dynamic>? homeSectionBlock(String id) {
  final source = RemoteUi.homeBlocksSet ? RemoteUi.homeBlocks : defaultHomeBlocks;
  for (final b in source) {
    if (b['id'] == id) return b['enabled'] == false ? null : b;
  }
  return null;
}

/// Puts the admin's custom blocks between the built-in Home sections.
/// A block's `at` is the number of built-in sections before it (0 = top).
List<Widget> mergeHomeBlocks(List<List<Widget>> sections) {
  final source = RemoteUi.homeBlocksSet ? RemoteUi.homeBlocks : defaultHomeBlocks;
  const hasHero = true; // the hero carousel is always on top, banners feed into it
  final blocks = [
    if (!source.any((b) => b['type'] == 'hero'))
      <String, dynamic>{'id': 'auto_hero', 'type': 'hero', 'at': 0},
    for (final b in source)
      if (b['enabled'] != false &&
          !kHomeSectionBlockIds.contains(b['id']) &&
          b['type'] != 'categories' &&
          !(hasHero && b['type'] == 'banner'))
        b,
  ];
  int at(Map<String, dynamic> b) =>
      (b['at'] is num) ? (b['at'] as num).toInt() : 999;
  final out = <Widget>[];
  for (var i = 0; i <= sections.length; i++) {
    for (final b in blocks.where((b) => at(b).clamp(0, sections.length) == i)) {
      out.add(HomeBlock(
          key: ValueKey('hb_${b['id']}_${homeRotateGen}_${b.hashCode}'),
          block: b));
    }
    if (i < sections.length) out.addAll(sections[i]);
  }
  return out;
}

/// Fuller Home out of the box, until the admin saves his own layout.
const List<Map<String, dynamic>> defaultHomeBlocks = [
  {'id': 'd_hero', 'type': 'hero', 'at': 0},
  {'id': 'd_chips', 'type': 'chips', 'at': 0},
  {'id': 'd_best', 'type': 'numbered', 'tkey': 'home_best_today', 'at': 5, 'rows': 10, 'source': 'rated'},
  {'id': 'd_new', 'type': 'courses', 'tkey': 'home_latest_courses', 'at': 6, 'rows': 8, 'style': 'row', 'source': 'latest'},
  {'id': 'd_free', 'type': 'courses', 'tkey': 'home_free_courses', 'at': 7, 'rows': 8, 'style': 'row', 'source': 'free'},
];


/// Hero carousel: the admin's banner images first, then COURSES from the whole
/// app (every published course with a cover), mixed across categories and
/// reshuffled each time Home opens. Tapping a slide opens that course.
class _HeroVideos extends StatefulWidget {
  const _HeroVideos({required this.fixed});
  final List<HeroSlide> fixed;

  @override
  State<_HeroVideos> createState() => _HeroVideosState();
}

class _HeroVideosState extends State<_HeroVideos> {
  List<Course> _pool = const [];
  List<Course> _order = [];
  int _cursor = 0;

  static List<Course> _source() {
    final a = _allCourses;
    if (a != null && a.isNotEmpty) return a;
    return CoursesScreen.cache.where((c) => c.status == 'published').toList();
  }

  void _build() {
    _pool = _source().where((c) => (c.coverUrl ?? '').startsWith('http')).toList();
    final groups = <String, List<Course>>{};
    for (final c in _pool) {
      groups.putIfAbsent((c.field ?? '').trim(), () => []).add(c);
    }
    final rnd = math.Random();
    final keys = groups.keys.toList()..shuffle(rnd);
    for (final g in groups.values) {
      g.shuffle(rnd);
    }
    final out = <Course>[];
    for (var i = 0; out.length < _pool.length; i++) {
      var any = false;
      for (final k in keys) {
        final g = groups[k]!;
        if (i < g.length) {
          out.add(g[i]);
          any = true;
        }
      }
      if (!any) break;
    }
    _order = out;
    _cursor = 0;
  }

  @override
  void initState() {
    super.initState();
    _build();
    if (_pool.isEmpty) {
      CoursesRepository.fetchCourses(limit: 150).then((rows) {
        _allCourses = rows.where((c) => c.status == 'published').toList();
        _allCoursesAt = DateTime.now();
        if (mounted) setState(_build);
      }).catchError((_) {});
    }
  }

  List<HeroSlide> _more(int n) {
    if (_order.isEmpty) return const [];
    final out = <HeroSlide>[];
    for (var i = 0; i < n; i++) {
      if (_cursor >= _order.length) _cursor = 0;
      final c = _order[_cursor++];
      out.add(HeroSlide(
          title: c.title,
          subtitle: (c.instructorName ?? '').isNotEmpty ? c.instructorName! : (c.field ?? ''),
          image: c.coverUrl,
          onTap: () => openHomeLink(context, 'course:${c.id}')));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (_order.isEmpty && widget.fixed.isEmpty) return const SizedBox.shrink();
    final secs = RemoteUi.limit('home_banner_seconds', 4).toInt();
    return HeroBanner(
        key: ValueKey('${_order.length}'),
        fixed: widget.fixed,
        more: _more,
        seconds: secs < 2 ? 2 : (secs > 30 ? 30 : secs));
  }
}
