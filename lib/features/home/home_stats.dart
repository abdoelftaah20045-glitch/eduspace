import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/net_stats.dart';
import '../certificates/data/certificates_repo.dart';
import '../courses/data/courses_repo.dart';

/// Account stats on Home: courses, completed lessons and valid certificates.
/// The numbers come from the same three sources the profile screen uses, so a
/// student sees one truth in both places. Nothing here needs new SQL.
/// The three counts the stats section shows.
class HomeCounts {
  const HomeCounts(this.courses, this.lessons, this.certs);
  final int courses;
  final int lessons;
  final int certs;
}

typedef HomeStatsLoader = Future<HomeCounts> Function();

class HomeStats extends StatefulWidget {
  const HomeStats({super.key, this.loader});

  /// Tests pass a loader. The app leaves it null and reads the database.
  final HomeStatsLoader? loader;

  @override
  State<HomeStats> createState() => _HomeStatsState();
}

class _HomeStatsState extends State<HomeStats> {
  int _courses = 0, _lessons = 0, _certs = 0;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => NetStats.scope('home_stats', _loadZ);

  Future<void> _loadZ() async {
    // This section fails alone: if its data cannot be read the error stops
    // here, the section shows its empty state and the rest of the home still
    // renders.
    try {
      final d =
          widget.loader != null ? await widget.loader!() : await _loadLive();
      _courses = d.courses;
      _lessons = d.lessons;
      _certs = d.certs;
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
  }

  Future<HomeCounts> _loadLive() async {
    final c = Supabase.instance.client;
    final uid = c.auth.currentUser?.id;
    if (uid == null) return const HomeCounts(0, 0, 0);
    final r = await Future.wait<dynamic>([
      CoursesRepository.fetchMyCourses(),
      c
          .from('lesson_progress')
          .select('lesson_id')
          .eq('user_id', uid)
          .eq('completed', true),
      CertificatesRepository.fetchMine(),
    ]);
    return HomeCounts(
      (r[0] as List).length,
      (r[1] as List).length,
      (r[2] as List).where((x) => x is Certificate && x.isValid).length,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    final s = S.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget card(IconData icon, Color col, int value, String label) => Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 4),
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            decoration: BoxDecoration(
              color: col.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(children: [
              Icon(icon, color: col, size: 20),
              const SizedBox(height: 6),
              Text('$value',
                  style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800, color: scheme.onSurface)),
              const SizedBox(height: 2),
              Text(label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(children: [
        card(Icons.menu_book_outlined, const Color(0xFF00897B), _courses,
            s.t('stat_courses')),
        card(Icons.check_circle_outline, const Color(0xFF2E9E5B), _lessons,
            s.t('stat_lessons')),
        card(Icons.workspace_premium_outlined, const Color(0xFFF29900), _certs,
            s.t('pref_certificates')),
      ]),
    );
  }
}
