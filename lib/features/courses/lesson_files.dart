import '../../core/upload_limit.dart';
import '../tenancy/data/tenancy_repo.dart';
import '../tenancy/limit_messages.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/attachment_viewer.dart';
import '../../core/l10n.dart';
import '../../core/offline_store.dart';
import '../../core/storage_urls.dart';
import '../library/downloads_screen.dart';
import '../../core/tenant.dart';

SupabaseClient get _c => Supabase.instance.client;

/// Files under a lesson. Students download; admins (canEdit) also upload
/// and delete. Stored in the free Supabase course-media bucket.
class LessonFiles extends StatefulWidget {
  const LessonFiles({super.key, required this.lessonId, this.canEdit = false});

  final String lessonId;
  final bool canEdit;

  @override
  State<LessonFiles> createState() => _LessonFilesState();
}

class _LessonFilesState extends State<LessonFiles> {
  List<Map<String, dynamic>> _rows = [];
  bool _busy = false;
  // A read that failed used to look exactly like a lesson with no files: the
  // section simply vanished, and the student was left thinking the teacher had
  // attached nothing. Say it did not load and offer a retry.
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('lesson_files')
          .select('id, name, file_url')
          .eq('lesson_id', widget.lessonId)
          .order('created_at');
      if (mounted) {
        setState(() {
          _rows = [for (final r in rows) Map<String, dynamic>.from(r)];
          _failed = false;
        });
      }
    } catch (e) {
      if (mounted && !TenancyRepository.isMissingSchema(e)) {
        setState(() => _failed = true);
      }
    }
  }

  Future<void> _add() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    if ((await f.length() ?? 0) > UploadLimit.maxBytes) {
      if (mounted) UploadLimit.warn(context);
      return;
    }
    final bytes = await f.readAsBytes();
    setState(() => _busy = true);
    try {
      final safe = f.name.replaceAll(RegExp(r'[^\w.\-]'), '_');
      final path =
          '${TenantContext.id}/lesson-files/${DateTime.now().millisecondsSinceEpoch}_$safe';
      await _c.storage.from('course-media').uploadBinary(path, bytes);
      Future<void> insertRow({required bool withSize}) =>
          _c.from('lesson_files').insert({
            'tenant_id': TenantContext.id,
            'lesson_id': widget.lessonId,
            'name': f.name,
            'file_url': 'storage://course-media/$path',
            // Counted against the organization's storage limit (part85). Until
            // that column exists the row is still saved, just uncounted.
            if (withSize) 'size_bytes': bytes.length,
          });
      try {
        await insertRow(withSize: true);
      } catch (e) {
        if (!TenancyRepository.isMissingSchema(e)) rethrow;
        await insertRow(withSize: false);
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _open(String url) async {
    final u = await resolveStorageUrl(url);
    if (!mounted) return;
    // Inside the app and from our own storage only: PDFs and images are
    // drawn on the device, anything else shows a note.
    openAttachment(context, url: u, title: '');
  }

  final Set<String> _saved = {};
  final Set<String> _saving = {};

  Future<void> _save(Map<String, dynamic> r) async {
    final id = '${r['id']}';
    final s = S.of(context);
    setState(() => _saving.add(id));
    try {
      await OfflineStore.download(
          id: id, name: '${r['name']}', url: '${r['file_url']}');
      if (mounted) {
        setState(() => _saved.add(id));
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('dl_done'))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('dl_failed'))));
      }
    }
    if (mounted) setState(() => _saving.remove(id));
  }

  Future<void> _tap(Map<String, dynamic> r) async {
    final local = await OfflineStore.localPath('${r['id']}');
    if (!mounted) return;
    if (local != null) {
      openOfflineFile(context, local, '${r['name']}');
    } else {
      _open('${r['file_url']}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    if (_rows.isEmpty && !widget.canEdit && !_failed) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          const Icon(Icons.attach_file),
          const SizedBox(width: 6),
          Expanded(
              child: Text(s.t('lesson_files'),
                  style: Theme.of(context).textTheme.titleSmall)),
          if (widget.canEdit)
            TextButton.icon(
              onPressed: _busy ? null : _add,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.upload_file),
              label: Text(s.t('upload_file')),
            ),
        ]),
        if (_failed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(children: [
              Expanded(
                child: Text(s.t('generic_error'),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
              TextButton(
                onPressed: () {
                  setState(() => _failed = false);
                  _load();
                },
                child: Text(s.t('retry')),
              ),
            ]),
          ),
        for (final r in _rows)
          ListTile(
            dense: true,
            leading: const Icon(Icons.description_outlined),
            title: Text('${r['name']}'),
            onTap: () => _tap(r),
            trailing: widget.canEdit
                ? IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final msg = S.of(context).t('generic_error');
                      try {
                        final done = await _c
                            .from('lesson_files')
                            .delete()
                            .eq('id', r['id'])
                            .select('id');
                        if ((done as List).isEmpty) {
                          throw Exception('file not deleted');
                        }
                      } catch (_) {
                        // A refused delete used to reload the list unchanged
                        // with no message, which reads as a dead tap.
                        messenger.showSnackBar(SnackBar(content: Text(msg)));
                        return;
                      }
                      _load();
                    },
                  )
                : (_saving.contains('${r['id']}')
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : IconButton(
                        icon: Icon(_saved.contains('${r['id']}')
                            ? Icons.offline_pin
                            : Icons.download_outlined),
                        onPressed: () => _save(r),
                      )),
          ),
      ],
    );
  }
}
