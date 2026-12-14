import 'dart:io';

import '../../core/chunked_upload.dart';
import '../../core/upload_limit.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/in_app_player.dart';
import '../../core/storage_urls.dart';
import '../courses/lesson_files.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/l10n.dart';
import 'data/admin_repo.dart';
import '../../core/youtube_channel.dart';
import '../../core/youtube_upload.dart';
import 'admin_youtube_screen.dart';
import '../../tenancy/limit_messages.dart';

/// Admin: create or edit one lesson.
class LessonEditScreen extends StatefulWidget {
  const LessonEditScreen({
    super.key,
    required this.courseId,
    required this.sectionId,
    this.lesson,
  });

  final String courseId;
  final String sectionId;
  final Map<String, dynamic>? lesson;

  @override
  State<LessonEditScreen> createState() => _LessonEditScreenState();
}

class _LessonEditScreenState extends State<LessonEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _title =
      TextEditingController(text: widget.lesson?['title'] as String? ?? '');
  late final _content = TextEditingController(
      text: widget.lesson?['content'] as String? ?? '');
  late final _mediaUrl = TextEditingController(
      text: widget.lesson?['media_url'] as String? ?? '');
  late final _duration = TextEditingController(
      text: widget.lesson?['duration_seconds'] != null
          ? (((widget.lesson!['duration_seconds'] as num) / 60).round())
              .toString()
          : '');
  late String _type = widget.lesson?['type'] as String? ?? 'text';
  late bool _freePreview =
      (widget.lesson?['is_free_preview'] as bool?) ?? false;
  late final _asgHours = TextEditingController(
      text: '${widget.lesson?['assignment_hours'] ?? ''}');
  late bool _hidden = (widget.lesson?['is_hidden'] as bool?) ?? false;
  late String _availability =
      (widget.lesson?['availability'] as String?) == 'date' ? 'date' : 'open';
  late DateTime? _openAt = widget.lesson?['available_at'] != null
      ? DateTime.tryParse(widget.lesson!['available_at'].toString())?.toLocal()
      : null;
  bool _saving = false;
  bool _uploading = false;

  bool get _uploadableType => const [
        'video',
        'pdf',
        'document',
        'presentation',
        'audio',
      ].contains(_type);

  Future<void> _pickMedia() async {
    final s = S.of(context);
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    if ((await f.length() ?? 0) > UploadLimit.maxBytes) {
      if (mounted) UploadLimit.warn(context);
      return;
    }
    final size = await f.length() ?? 0;
    final diskPath = f.path;
    setState(() => _uploading = true);
    try {
      if (diskPath == null) {
        // No file on disk to read in slices (unusual picker): send it whole,
        // as before, rather than failing the upload.
        final fBytes = await f.readAsBytes();
        if (!mounted) return;
        final ref = await AdminRepository.uploadLessonMedia(
            fileName: f.name, bytes: fBytes);
        if (mounted) setState(() => _mediaUrl.text = ref);
        return;
      }
      // Slices, real progress, cancel, and resume after a drop.
      final progress = ValueNotifier<UploadProgress>(UploadProgress(0, size));
      final task = AdminRepository.lessonMediaUpload(
        fileName: f.name,
        file: File(diskPath),
        onProgress: (p) => progress.value = p,
      );
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UploadDialog(task: task, progress: progress),
      );
      // Not disposed on purpose: a cancelled upload can still deliver one last
      // progress tick, and a notifier is collected with the screen anyway.
      if (!mounted) return;
      if (ok == true) setState(() => _mediaUrl.text = task.storageRef);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Uploads the lesson video to the organization's own YouTube channel and
  /// puts the returned link in the media field, so the existing player plays it
  /// exactly like a pasted link. The pasted-link path stays where it is.
  Future<void> _uploadVideoToYoutube() async {
    final s = S.of(context);
    var connected = false;
    try {
      final st = await YoutubeChannel.status();
      connected = st['connected'] == true;
    } catch (_) {
      connected = false;
    }
    if (!mounted) return;
    if (!connected) {
      // No channel, no upload: say where to connect it instead of failing later.
      final go = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(s.t('yt_admin_title')),
          content: Text(s.t('yt_up_need_channel')),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(s.t('cancel'))),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(s.t('yt_up_open_channel'))),
          ],
        ),
      );
      if (go == true && mounted) {
        await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => const AdminYoutubeScreen()));
      }
      return;
    }
    final picked = await FilePicker.pickFiles(type: FileType.video);
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    final diskPath = f.path;
    final size = await f.length() ?? 0;
    if (diskPath == null || size <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
      return;
    }
    setState(() => _uploading = true);
    try {
      final progress = ValueNotifier<UploadProgress>(UploadProgress(0, size));
      final title = _title.text.trim();
      final task = YoutubeUpload(
        file: File(diskPath),
        title: title.isEmpty ? f.name : title,
        description: _content.text.trim(),
        onProgress: (p) => progress.value = p,
      );
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UploadDialog(task: task, progress: progress),
      );
      if (!mounted) return;
      final url = task.watchUrl;
      if (ok == true && url != null) {
        setState(() => _mediaUrl.text = url);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('yt_up_done'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// The button beside the media field. A video goes to the organization's
  /// YouTube channel; every other kind goes to our own storage, as before.
  Widget _uploadButton(S s) {
    if (_uploading) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final video = _type == 'video';
    return IconButton(
      tooltip: s.t(video ? 'yt_up_upload' : 'upload_file'),
      icon: const Icon(Icons.upload_outlined),
      onPressed: video ? _uploadVideoToYoutube : _pickMedia,
    );
  }

  static const _types = [
    'video',
    'text',
    'pdf',
    'document',
    'presentation',
    'audio',
    'link',
    'live',
    'quiz',
    'assignment',
  ];

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _mediaUrl.dispose();
    _duration.dispose();
    super.dispose();
  }

  Future<void> _pickOpenAt() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: _openAt ?? now,
        firstDate: now.subtract(const Duration(days: 365)),
        lastDate: now.add(const Duration(days: 365 * 5)));
    if (d == null || !mounted) return;
    final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(_openAt ?? now));
    if (!mounted) return;
    setState(() => _openAt = DateTime(
        d.year, d.month, d.day, t?.hour ?? 0, t?.minute ?? 0));
  }

  /// True when the video's owner turned embedding off, so the app cannot play
  /// it. Network trouble answers false: saving never depends on a lookup.
  Future<bool> _embedBlocked(String url) async {
    final id = RegExp(r'(?:youtu\.be/|v=|/embed/|/live/|/shorts/)([A-Za-z0-9_-]{11})')
        .firstMatch(url)
        ?.group(1);
    if (id == null) return false;
    for (var i = 0; i < 2; i++) {
      try {
        final r = await http
            .get(Uri.parse('https://www.youtube.com/oembed'
                '?url=https://www.youtube.com/watch?v=$id&format=json'))
            .timeout(const Duration(seconds: 8));
        if (r.statusCode == 200) return false;
        if (r.statusCode == 401) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> _save() async {
    final s = S.of(context);
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    // A lesson whose video cannot play inside the app must not reach a student:
    // save it hidden and say why, so the admin fixes the video, not the class.
    var hidden = _hidden;
    var blocked = false;
    final mediaUrl = _mediaUrl.text.trim();
    if (_type == 'video' && mediaUrl.isNotEmpty) {
      blocked = await _embedBlocked(mediaUrl);
      if (blocked) hidden = true;
    }
    final minutes = int.tryParse(_duration.text.trim());
    final values = <String, dynamic>{
      'course_id': widget.courseId,
      'section_id': widget.sectionId,
      'title': _title.text.trim(),
      'type': _type,
      'content': _content.text.trim(),
      'media_url': _mediaUrl.text.trim().isEmpty ? null : _mediaUrl.text.trim(),
      'duration_seconds': minutes != null ? minutes * 60 : null,
      'is_free_preview': _freePreview,
      'is_hidden': hidden,
      if (widget.lesson != null && widget.lesson!.containsKey('assignment_hours'))
        'assignment_hours': int.tryParse(_asgHours.text.trim()),
      'availability': _availability,
      'available_at': _availability == 'date'
          ? _openAt?.toUtc().toIso8601String()
          : null,
    };
    try {
      if (widget.lesson == null) {
        await AdminRepository.addLesson(values);
      } else {
        await AdminRepository.updateLesson(
            widget.lesson!['id'] as String, values);
      }
      if (!mounted) return;
      if (blocked) {
        _hidden = true;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('video_embed_saved_hidden'))));
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.lesson == null ? s.t('new_lesson') : s.t('edit_lesson')),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16),
          children: [
            TextFormField(
              controller: _title,
              decoration: InputDecoration(labelText: s.t('lesson_title')),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? s.t('required_field') : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _type,
              decoration: InputDecoration(labelText: s.t('lesson_type')),
              items: _types
                  .map((t) =>
                      DropdownMenuItem(value: t, child: Text(s.t('type_$t'))))
                  .toList(),
              onChanged: (v) => setState(() => _type = v ?? 'text'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _mediaUrl,
              decoration: InputDecoration(
                labelText: s.t('media_url'),
                helperText: _type == 'video'
                    ? s.t('video_upload_hint')
                    : s.t('media_url_hint'),
                suffixIcon: _uploadableType ? _uploadButton(s) : null,
              ),
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _duration,
              decoration: InputDecoration(labelText: s.t('duration_minutes')),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _content,
              decoration: InputDecoration(labelText: s.t('lesson_content')),
              maxLines: 5,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              value: _freePreview,
              onChanged: (v) => setState(() => _freePreview = v),
              title: Text(s.t('free_preview')),
              subtitle: Text(s.t('free_preview_hint')),
            ),
            if (widget.lesson != null && widget.lesson!.containsKey('assignment_hours'))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: TextField(
                  controller: _asgHours,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                      labelText: s.t('le_asg_hours'),
                      border: const OutlineInputBorder()),
                ),
              ),
            SwitchListTile(
              value: _hidden,
              onChanged: (v) => setState(() => _hidden = v),
              title: Text(s.t('lesson_hidden')),
              subtitle: Text(s.t('lesson_hidden_hint')),
            ),
            DropdownButtonFormField<String>(
              initialValue: _availability,
              decoration: InputDecoration(labelText: s.t('lesson_open_mode')),
              items: [
                DropdownMenuItem(
                    value: 'open', child: Text(s.t('open_now'))),
                DropdownMenuItem(
                    value: 'date', child: Text(s.t('open_on_date'))),
              ],
              onChanged: (v) => setState(() => _availability = v ?? 'open'),
            ),
            if (_availability == 'date')
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_outlined),
                title: Text(_openAt == null
                    ? s.t('pick_date')
                    : _openAt!.toString().substring(0, 16)),
                onTap: _pickOpenAt,
              ),
            if (_type == 'video' || _type == 'live')
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () async {
                    final u = await resolveStorageUrl(_mediaUrl.text.trim());
                    if (u.isEmpty || !context.mounted) return;
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => InAppPlayerScreen(
                            url: u, title: _title.text.trim())));
                  },
                  icon: const Icon(Icons.play_circle_outline),
                  label: Text(s.t('preview_video')),
                ),
              ),
            const Divider(height: 32),
            if (widget.lesson != null)
              LessonFiles(
                  lessonId: widget.lesson!['id'].toString(), canEdit: true)
            else
              Text(s.t('lesson_files_save_first')),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(s.t('save')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Progress for one resumable upload, with a cancel while it runs and a retry
/// that resumes from where the server stopped.
class _UploadDialog extends StatefulWidget {
  const _UploadDialog({required this.task, required this.progress});

  final ResumableTransfer task;
  final ValueNotifier<UploadProgress> progress;

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(widget.task.start);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.of(context).pop(true);
    } on UploadCancelled {
      if (mounted) Navigator.of(context).pop(false);
    } on YoutubeUploadError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _explain(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  /// Names the real cause in the admin's language: the daily upload limit, a
  /// channel that has to be connected again, or a video YouTube refused.
  String _explain(YoutubeUploadError e) {
    final s = S.of(context);
    if (e.code == 'quota') return s.t('yt_up_quota');
    if (e.code == 'invalid_grant' || e.code == 'not_connected') {
      return s.t('yt_up_reconnect');
    }
    if (e.code == 'not_admin') return s.t('yt_not_admin');
    if (e.code == 'not_configured') return s.t('yt_not_set_up');
    if (e.code == 'rejected') {
      return '${s.t('yt_up_rejected')} ${e.detail}'.trim();
    }
    return '${s.t('yt_failed')} ${e.detail}'.trim();
  }

  Future<void> _cancel() async {
    await widget.task.cancel();
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text(s.t('up_uploading')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        ValueListenableBuilder<UploadProgress>(
          valueListenable: widget.progress,
          builder: (_, p, __) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: p.fraction),
              const SizedBox(height: 10),
              Text('${p.percent}%  (${_mb(p.sent)} / ${_mb(p.total)} MB)'),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(s.t('up_failed'),
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 4),
          Text(_error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ]),
      actions: [
        TextButton(onPressed: _cancel, child: Text(s.t('cancel'))),
        if (!_busy && _error != null)
          FilledButton(
              onPressed: () => _run(widget.task.resume),
              child: Text(s.t('retry'))),
      ],
    );
  }

  static String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);
}
