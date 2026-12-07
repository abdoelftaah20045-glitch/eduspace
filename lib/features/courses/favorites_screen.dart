import '../../core/maintenance.dart';
import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'courses_screen.dart';
import 'data/course_models.dart';
import 'data/courses_repo.dart';

/// Favorite courses (doc section 20).
class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({super.key});

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  List<Course>? _courses;

  @override
  void initState() {
    super.initState();
    _warm();
    _load();
  }

  /// Shows the last saved favorites straight away, before the network answers.
  Future<void> _warm() async {
    if (_courses != null) return;
    final saved = await CoursesRepository.savedFavorites();
    if (!mounted || _courses != null || saved.isEmpty) return;
    setState(() => _courses = saved);
  }

  bool _failed = false;

  Future<void> _load() async {
    try {
      final courses = await CoursesRepository.fetchFavoriteCourses();
      if (mounted) {
        setState(() {
          _courses = courses;
          _failed = false;
        });
      }
    } catch (_) {
      // No signal: the favorites we last saw still stand.
      final saved = await CoursesRepository.savedFavorites();
      if (mounted) {
        setState(() {
          _courses = saved;
          _failed = saved.isEmpty;
        });
      }
    }
  }

  /// Removing a favorite from the list (spec S16): swiping it away drops the
  /// row on the server too, and it comes back if the server did not take it.
  Future<void> _remove(Course c) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _courses = [
        for (final x in _courses ?? const <Course>[])
          if (x.id != c.id) x
      ];
    });
    messenger.showSnackBar(SnackBar(content: Text(s.t('mc_removed'))));
    try {
      await CoursesRepository.setFavorite(c.id, false);
    } catch (_) {
      if (!mounted) return;
      setState(() => _courses = [c, ...?_courses]);
      // It came back because the server did not take it, so say that instead
      // of leaving the "removed" message standing.
      messenger.showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  @override
  Widget build(BuildContext context) =>
      MaintenanceGate(pageKey: 'favorites', child: Builder(builder: _mtBuild));

  Widget _mtBuild(BuildContext context) {
    final s = S.of(context);
    final courses = _courses;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('favorites'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: courses == null
            ? const Center(child: CircularProgressIndicator())
            : courses.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      const SizedBox(height: 80),
                      Icon(
                          _failed ? Icons.error_outline : Icons.favorite_border,
                          size: 56, color: Colors.grey),
                      const SizedBox(height: 12),
                      Center(
                        child: Text(
                            s.t(_failed ? 'generic_error' : 'no_favorites'),
                            style: const TextStyle(color: Colors.grey)),
                      ),
                      if (_failed)
                        Center(
                          child: TextButton(
                              onPressed: _load, child: Text(s.t('retry'))),
                        ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
                    itemCount: courses.length,
                    itemBuilder: (context, i) {
                      final c = courses[i];
                      return Dismissible(
                        key: ValueKey(c.id),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          alignment: AlignmentDirectional.centerEnd,
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          color: Colors.red.withValues(alpha: .15),
                          child: const Icon(Icons.favorite_border),
                        ),
                        onDismissed: (_) => _remove(c),
                        child: CourseCard(course: c),
                      );
                    },
                  ),
      ),
    );
  }
}
