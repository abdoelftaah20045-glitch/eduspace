import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/attachment_viewer.dart';
import '../../core/l10n.dart';
import '../../core/storage_urls.dart';
import 'data/course_models.dart';

/// Every file attached to a lesson in this course, gathered in one place on
/// the course page, each shown with the lesson it belongs to. Files are still
/// uploaded under a lesson; this section only collects them, so it needs no
/// new table and no change to how admins upload.
class CourseFiles extends StatefulWidget {
  const CourseFiles({super.key, required this.lessons});

  final List<Lesson> lessons;

  @override
  State<CourseFiles> createState() => _CourseFilesState();
}

class _CourseFilesState extends State<CourseFiles> {
  List<Map<String, dynamic>> _rows = const [];
  Map<String, String> _lessonTitles = const {};
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ids = [for (final l in widget.lessons) l.id];
    _lessonTitles = {for (final l in widget.lessons) l.id: l.title};
    var out = <Map<String, dynamic>>[];
    if (ids.isNotEmpty) {
      try {
        final rows = await Supabase.instance.client
            .from('lesson_files')
            .select('id, name, file_url, lesson_id')
            .inFilter('lesson_id', ids)
            .order('created_at');
        out = [for (final r in rows) Map<String, dynamic>.from(r as Map)];
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _rows = out;
        _ready = true;
      });
    }
  }

  Future<void> _open(String url) async {
    final u = await resolveStorageUrl(url);
    if (!mounted) return;
    openAttachment(context, url: u, title: '');
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    final s = S.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.folder_open_outlined, size: 20, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(s.t('course_files'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ),
      ]),
      if (_rows.isEmpty)
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 6, bottom: 4),
          child: Text(s.t('course_files_empty'),
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
        )
      else
        for (final r in _rows)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text('${r['name'] ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              _lessonTitles['${r['lesson_id']}'] ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _open('${r['file_url']}'),
          ),
    ]);
  }
}
