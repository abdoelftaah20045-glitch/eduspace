import '../../core/scoped_cache.dart';
import 'file_import_screen.dart';
import 'admin_duplicates_screen.dart';
import 'admin_blocked_videos_screen.dart';
import 'admin_audit_screen.dart';
import 'archive_video_import_screen.dart';
import 'youtube_import_screen.dart';
import '../../core/search_norm.dart';
import 'package:flutter/material.dart';
import '../../core/tenant.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import 'course_content_screen.dart';
import 'course_edit_screen.dart';
import 'data/admin_cache.dart';
import 'data/admin_repo.dart';
import 'data/admin_tools_repo.dart';
import 'import_job.dart';

/// Admin: all courses with status, plus create/delete.
class AdminCoursesScreen extends StatefulWidget {
  const AdminCoursesScreen({super.key});

  @override
  State<AdminCoursesScreen> createState() => _AdminCoursesScreenState();
}

class _AdminCoursesScreenState extends State<AdminCoursesScreen> {
  static final _cache = ScopedCache<List<Map<String, dynamic>>>();
  List<Map<String, dynamic>>? _courses = _cache.get();
  String _query = '';
  String? _statusFilter;
  String? _catFilter; // null = all, '' = no category
  String? _loadError;
  // The video-health run is a platform-wide job (0057: video_health_run_now
  // raises 'admin only' for anyone who is not the platform owner), so the button
  // that starts it is shown to the platform owner only. A content manager used
  // to see it and get a raw 'admin only' error from the server.
  bool _platformOwner = false;

  @override
  void initState() {
    super.initState();
    _warm();
    if (!_cache.fresh(const Duration(minutes: 2))) _load();
    ImportJob.courseTick.addListener(_load);
    AdminRepository.isPlatformOwner().then((v) {
      if (mounted) setState(() => _platformOwner = v);
    }, onError: (_) {});
  }

  /// Shows the last saved courses straight away, before the network answers.
  Future<void> _warm() async {
    if (_courses != null) return;
    final saved = await AdminCache.load('courses');
    if (!mounted || _courses != null) return;
    if (saved.isNotEmpty) setState(() => _courses = saved);
  }

  @override
  void dispose() {
    ImportJob.courseTick.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await AdminRepository.fetchAllCourses();
      AdminCache.save('courses', rows);
      if (!mounted) return;
      setState(() {
        _courses = rows;
        _cache.set(rows);
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _courses ??= const [];
        _loadError = '$e';
      });
    }
  }

  /// Asks whether to notify users. Returns null when cancelled.
  Future<bool?> _askNotify(String title, String body, bool initial) {
    final s = S.of(context);
    var notify = initial;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(title),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            if (body.isNotEmpty) Text(body),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.t('course_notify_users')),
              value: notify,
              onChanged: (v) => setD(() => notify = v),
            ),
          ]),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(s.t('cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, notify),
                child: Text(s.t('course_publish'))),
          ],
        ),
      ),
    );
  }

  Future<void> _setStatus(Map<String, dynamic> c, String status) async {
    final s = S.of(context);
    var notify = false;
    if (status == 'published') {
      final r = await _askNotify(
          s.t('course_publish'), c['title'] as String? ?? '', true);
      if (r == null) return;
      notify = r;
    }
    try {
      await AdminToolsRepository.setCourseStatus(c['id'] as String, status,
          notify: notify);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('course_status_done'))));
      _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  Future<void> _bulkPublish(List<Map<String, dynamic>> shown) async {
    final s = S.of(context);
    final drafts = shown.where((c) => c['status'] == 'draft').toList();
    if (drafts.isEmpty) return;
    final r = await _askNotify(s.t('bulk_publish'),
        '${s.t('bulk_publish_body')}: ${drafts.length}', false);
    if (r == null) return;
    var ok = 0;
    for (final c in drafts) {
      try {
        await AdminToolsRepository.setCourseStatus(c['id'] as String, 'published',
            notify: r);
        ok++;
      } catch (_) {}
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${s.t('course_status_done')}: $ok/${drafts.length}')));
    _load();
  }

  Future<void> _delete(Map<String, dynamic> course) async {
    final s = S.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('delete_course')),
        content: Text(course['title'] as String? ?? ''),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.t('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await AdminRepository.deleteCourse(course['id'] as String);
      _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  Widget _catChips(S s) {
    final counts = <String, int>{};
    var none = 0;
    for (final c in _courses ?? const <Map<String, dynamic>>[]) {
      final f = (c['field']?.toString() ?? '').trim();
      if (f.isEmpty) {
        none++;
      } else {
        counts[f] = (counts[f] ?? 0) + 1;
      }
    }
    final names = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    Widget chip(String label, bool sel, VoidCallback f) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ChoiceChip(label: Text(label), selected: sel, onSelected: (_) => f()),
        );
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          chip(s.t('audience_all'), _catFilter == null,
              () => setState(() => _catFilter = null)),
          if (none > 0)
            chip(S.of(context).t('cr_uncat').replaceAll('{n}', '$none'), _catFilter == '',
                () => setState(() => _catFilter = '')),
          for (final n in names)
            chip('$n (${counts[n]})', _catFilter == n,
                () => setState(() => _catFilter = n)),
        ],
      ),
    );
  }

  Widget _filters(S s) {
    const statuses = ['draft', 'published', 'archived'];
    return Column(
      children: [
        TextField(
          decoration: InputDecoration(
            hintText: s.t('search_courses'),
            prefixIcon: const Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => _query = v.trim()),
        ),
        _catChips(s),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FilterChip(
                  label: Text(s.t('audience_all')),
                  selected: _statusFilter == null,
                  onSelected: (_) => setState(() => _statusFilter = null),
                ),
              ),
              for (final st in statuses)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FilterChip(
                    label: Text(s.t('status_$st')),
                    selected: _statusFilter == st,
                    onSelected: (_) => setState(() => _statusFilter = st),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Publishes every draft course that has at least one lesson (empty drafts
  /// stay drafts). Asks first; does not notify students.
  Future<void> _publishAllDrafts() async {
    final db = Supabase.instance.client;
    try {
      final dr = await db
          .from('courses')
          .select('id')
          .eq('status', 'draft')
          .eq('tenant_id', TenantContext.id)
          .limit(4000);
      final drafts = [for (final r in dr as List) '${(r as Map)['id']}'];
      final withLessons = <String>{};
      for (var i = 0; i < drafts.length; i += 150) {
        final chunk = drafts.sublist(i, i + 150 > drafts.length ? drafts.length : i + 150);
        final lr = await db.from('lessons').select('course_id').inFilter('course_id', chunk).limit(10000);
        for (final x in lr as List) {
          withLessons.add('${(x as Map)['course_id']}');
        }
      }
      final ids = drafts.where(withLessons.contains).toList();
      if (!mounted) return;
      if (ids.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(S.of(context).t('cr_no_drafts'))));
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(S.of(context).t('cr_publish_q').replaceAll('{n}', '${ids.length}')),
          content: Text(S.of(context).t('cr_publish_note')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.of(context).t('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.of(context).t('cr_publish'))),
          ],
        ),
      );
      if (ok != true) return;
      // Count what the server actually changed: a scoped admin without course
      // write gets zero rows and no error, so the planned count would be a lie.
      var changed = 0;
      for (var i = 0; i < ids.length; i += 100) {
        final chunk = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
        final done = await db.from('courses').update({
          'status': 'published',
          'updated_at': DateTime.now().toIso8601String(),
        }).inFilter('id', chunk).select('id');
        changed += (done as List).length;
      }
      if (changed == 0) throw Exception('courses not published');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(S.of(context).t('cr_published_n').replaceAll('{n}', '$changed'))));
      _load();
    } catch (e) {
      if (!mounted) return;
      final t = '$e';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t.length > 160 ? t.substring(0, 160) : t)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final all = _courses;
    final courses = all
        ?.where((c) =>
            (_statusFilter == null || c['status'] == _statusFilter) &&
            (_catFilter == null ||
                (c['field']?.toString() ?? '').trim() == _catFilter) &&
            matchesSearch(_query, [
              c['title']?.toString(),
              c['instructor_name']?.toString(),
              c['field']?.toString(),
              c['description']?.toString(),
            ]))
        .toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.t('admin_courses')), actions: [
        if (courses != null && courses.any((c) => c['status'] == 'draft'))
          IconButton(
            tooltip: s.t('bulk_publish'),
            icon: const Icon(Icons.publish),
            onPressed: () => _bulkPublish(courses),
          ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const CourseEditScreen()))
              .then((_) => _load());
        },
        icon: const Icon(Icons.add),
        label: Text(s.t('new_course')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const YoutubeImportScreen()))
                    .then((_) => _load()),
                icon: const Icon(Icons.cloud_download_outlined),
                label: Text(S.of(context).t('cr_import_yt')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const FileImportScreen()))
                    .then((_) => _load()),
                icon: const Icon(Icons.upload_file),
                label: Text(S.of(context).t('bk_import')),
              ),
            ),
          ]),
        ),
        if (_platformOwner)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const AdminBlockedVideosScreen()))
                    .then((_) => _load()),
                icon: const Icon(Icons.verified_outlined),
                label: Text(S.of(context).t('bv_title')),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const AdminAuditScreen()))
                  .then((_) => _load()),
              icon: const Icon(Icons.verified_outlined),
              label: Text(S.of(context).t('au_title')),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const AdminDuplicatesScreen()))
                  .then((_) => _load()),
              icon: const Icon(Icons.verified_outlined),
              label: Text(S.of(context).t('dp_title')),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _publishAllDrafts,
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(S.of(context).t('cr_publish_all')),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const ArchiveVideoImportScreen()))
                  .then((_) => _load()),
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(S.of(context).t('cr_import_archive')),
            ),
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 0), child: _filters(s)),
        Expanded(child: courses == null
          ? const Center(child: CircularProgressIndicator())
          : courses.isEmpty
              ? ListView(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16), children: [
                  const SizedBox(height: 40),
                  if (_loadError != null && (all ?? const []).isEmpty) ...[
                    Center(child: Text(s.t('generic_error'))),
                    const SizedBox(height: 8),
                    Center(
                        child: Text(_loadError!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11))),
                    const SizedBox(height: 8),
                    Center(
                        child: OutlinedButton(
                            onPressed: _load, child: Text(s.t('retry')))),
                  ] else
                    Center(child: Text(s.t('no_courses'))),
                ])
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
                    itemCount: courses.length,
                    itemBuilder: (context, i) {
                      final c = courses[i];
                      final status = c['status'] as String? ?? 'draft';
                      final price = (c['price'] as num?)?.toDouble() ?? 0;
                      return Card(
                        child: ListTile(
                          title: Text(c['title'] as String? ?? ''),
                          subtitle: Text(
                            '${s.t('status_$status')} • ${price <= 0 ? s.t('free') : '${price.toStringAsFixed(0)} ${c['currency'] ?? 'EGP'}'}',
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (v) {
                              if (v == 'edit') {
                                Navigator.of(context)
                                    .push(MaterialPageRoute(
                                        builder: (_) =>
                                            CourseEditScreen(course: c)))
                                    .then((_) => _load());
                              } else if (v == 'content') {
                                Navigator.of(context)
                                    .push(MaterialPageRoute(
                                        builder: (_) => CourseContentScreen(
                                              courseId: c['id'] as String,
                                              courseTitle:
                                                  c['title'] as String? ?? '',
                                            )))
                                    .then((_) => _load());
                              } else if (v == 'delete') {
                                _delete(c);
                              } else if (v == 'publish') {
                                _setStatus(c, 'published');
                              } else if (v == 'draft') {
                                _setStatus(c, 'draft');
                              } else if (v == 'archive') {
                                _setStatus(c, 'archived');
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                  value: 'content',
                                  child: Text(s.t('manage_content'))),
                              PopupMenuItem(
                                  value: 'edit', child: Text(s.t('edit'))),
                              if (status != 'published')
                                PopupMenuItem(
                                    value: 'publish',
                                    child: Text(s.t('course_publish'))),
                              if (status == 'published')
                                PopupMenuItem(
                                    value: 'draft',
                                    child: Text(s.t('course_unpublish'))),
                              if (status != 'archived')
                                PopupMenuItem(
                                    value: 'archive',
                                    child: Text(s.t('course_archive'))),
                              PopupMenuItem(
                                  value: 'delete',
                                  child: Text(s.t('delete'))),
                            ],
                          ),
                          onTap: () {
                            Navigator.of(context)
                                .push(MaterialPageRoute(
                                    builder: (_) => CourseContentScreen(
                                          courseId: c['id'] as String,
                                          courseTitle:
                                              c['title'] as String? ?? '',
                                        )))
                                .then((_) => _load());
                          },
                        ),
                      );
                    },
                  ),
                )),
      ]),
    );
  }
}
