import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/net_stats.dart';
import '../assignments/assignments_screen.dart';
import '../assignments/data/assignments_repo.dart';
import '../courses/data/courses_repo.dart';

/// Required tasks and assignments on Home: the work still to be handed in,
/// soonest deadline first. It reads the same two tables the course page reads
/// (assignments, assignment_submissions), so nothing here needs new SQL.
typedef HomeAssignmentsLoader = Future<List<Assignment>> Function();

class HomeAssignments extends StatefulWidget {
  const HomeAssignments({super.key, this.loader});

  /// Tests pass a loader. The app leaves it null and reads the database.
  final HomeAssignmentsLoader? loader;

  @override
  State<HomeAssignments> createState() => _HomeAssignmentsState();
}

class _HomeAssignmentsState extends State<HomeAssignments> {
  List<Assignment> _items = const [];
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => NetStats.scope('home_assignments', _loadZ);

  Future<void> _loadZ() async {
    // This section fails alone: a read error stops here, the section shows
    // nothing, and the rest of the home still renders.
    var out = <Assignment>[];
    try {
      out = widget.loader != null ? await widget.loader!() : await _loadLive();
    } catch (_) {}
    _items = out.take(3).toList();
    if (mounted) setState(() => _ready = true);
  }

  Future<List<Assignment>> _loadLive() async {
    final c = Supabase.instance.client;
    final uid = c.auth.currentUser?.id;
    if (uid == null) return const [];
    final courses = await CoursesRepository.fetchMyCourses();
    final ids = [for (final x in courses) x.id];
    if (ids.isEmpty) return const [];
    final rows = await c
        .from('assignments')
        .select()
        .inFilter('course_id', ids)
        .order('due_at', ascending: true);
    final all = [
      for (final r in rows)
        Assignment.fromMap(Map<String, dynamic>.from(r as Map))
    ];
    final submitted = <String>{};
    if (all.isNotEmpty) {
      final subs = await c
          .from('assignment_submissions')
          .select('assignment_id')
          .eq('user_id', uid)
          .inFilter('assignment_id', [for (final a in all) a.id]);
      for (final s in subs) {
        submitted.add('${(s as Map)['assignment_id']}');
      }
    }
    return [
      for (final a in all)
        if (!submitted.contains(a.id)) a
    ];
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
        Text(s.t('assignments_label'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        for (final a in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => AssignmentsScreen(courseId: a.courseId))),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(children: [
                  Icon(Icons.assignment_outlined,
                      size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(a.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w700)),
                          if (a.dueAt != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              '${s.t('due_at')}: ${fmt.format(a.dueAt!.toLocal())}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ]),
                  ),
                  if (a.isOverdue)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(s.t('overdue'),
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: scheme.error)),
                    ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
