import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/net_stats.dart';

/// One line of activity: a lesson opened or an assignment handed in.
class HomeActivityItem {
  const HomeActivityItem(this.kind, this.title, this.subtitle, this.when);
  final String kind; // 'lesson' or 'task'
  final String title;
  final String subtitle;
  final DateTime when;
}

typedef HomeActivityLoader = Future<List<HomeActivityItem>> Function();

/// Latest activity on Home: the lessons the student opened or finished and the
/// assignments they handed in, newest first. It reads lesson_progress and
/// assignment_submissions, the same tables the course pages already read, so
/// no SQL is needed.
class HomeActivity extends StatefulWidget {
  const HomeActivity({super.key, this.loader});

  /// Tests pass a loader. The app leaves it null and reads the database.
  final HomeActivityLoader? loader;

  @override
  State<HomeActivity> createState() => _HomeActivityState();
}

class _HomeActivityState extends State<HomeActivity> {
  List<HomeActivityItem> _items = const [];
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => NetStats.scope('home_activity', _loadZ);

  Future<void> _loadZ() async {
    // This section fails alone: a read error stops here, the section shows
    // nothing, and the rest of the home still renders.
    var out = <HomeActivityItem>[];
    try {
      out = widget.loader != null ? await widget.loader!() : await _loadLive();
    } catch (_) {}
    // Sort a copy: a loader may hand back a const or otherwise fixed list,
    // and sorting that in place throws and leaves the section empty.
    final sorted = <HomeActivityItem>[...out]
      ..sort((a, b) => b.when.compareTo(a.when));
    _items = sorted.take(5).toList();
    if (mounted) setState(() => _ready = true);
  }

  Future<List<HomeActivityItem>> _loadLive() async {
    final c = Supabase.instance.client;
    final uid = c.auth.currentUser?.id;
    if (uid == null) return const [];
    final out = <HomeActivityItem>[];
    try {
      final lp = await c
          .from('lesson_progress')
          .select('*, lessons(*, courses(*))')
          .eq('user_id', uid)
          .order('last_viewed_at', ascending: false)
          .limit(8);
      for (final r in lp) {
        final m = Map<String, dynamic>.from(r as Map);
        final when = DateTime.tryParse('${m['last_viewed_at'] ?? ''}');
        final lesson = m['lessons'];
        if (when == null || lesson is! Map) continue;
        final course = lesson['courses'];
        out.add(HomeActivityItem(
          'lesson',
          '${lesson['title'] ?? ''}',
          course is Map ? '${course['title'] ?? ''}' : '',
          when.toLocal(),
        ));
      }
    } catch (_) {}
    try {
      final subs = await c
          .from('assignment_submissions')
          .select('assignment_id, submitted_at')
          .eq('user_id', uid)
          .order('submitted_at', ascending: false)
          .limit(5);
      final rows = [for (final r in subs) Map<String, dynamic>.from(r as Map)];
      final ids = [
        for (final m in rows)
          if ('${m['assignment_id'] ?? ''}'.isNotEmpty) '${m['assignment_id']}'
      ];
      final titles = <String, String>{};
      if (ids.isNotEmpty) {
        final a = await c.from('assignments').select('id, title').inFilter('id', ids);
        for (final r in a) {
          final m = Map<String, dynamic>.from(r as Map);
          titles['${m['id']}'] = '${m['title'] ?? ''}';
        }
      }
      for (final m in rows) {
        final when = DateTime.tryParse('${m['submitted_at'] ?? ''}');
        final id = '${m['assignment_id'] ?? ''}';
        if (when == null || id.isEmpty) continue;
        out.add(HomeActivityItem('task', titles[id] ?? '', '', when.toLocal()));
      }
    } catch (_) {}
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready || _items.isEmpty) return const SizedBox.shrink();
    final s = S.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fmt = DateFormat('d MMM', s.locale.languageCode);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.t('latest_activity'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final a in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  a.kind == 'task'
                      ? Icons.assignment_turned_in_outlined
                      : Icons.play_circle_outline,
                  size: 19,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.title.isEmpty
                            ? s.t(a.kind == 'task'
                                ? 'assignments_label'
                                : 'stat_lessons')
                            : a.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          s.t(a.kind == 'task'
                              ? 'assignments_label'
                              : 'stat_lessons'),
                          if (a.subtitle.isNotEmpty) a.subtitle,
                          fmt.format(a.when),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11.5, color: scheme.onSurfaceVariant),
                      ),
                    ]),
              ),
            ]),
          ),
      ]),
    );
  }
}
