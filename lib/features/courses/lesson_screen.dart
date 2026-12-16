import '../ai/ai_fab.dart';
import '../../core/attachment_viewer.dart';
import '../../core/in_app_player.dart';
import 'lesson_files.dart';
import 'lesson_exam_card.dart';
import 'lesson_assignment_card.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../admin/data/admin_repo.dart';
import '../tenancy/limit_messages.dart';
import 'lesson_links.dart';

import '../../core/storage_urls.dart';
import 'package:video_player/video_player.dart';

import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import 'data/course_models.dart';
import 'data/courses_repo.dart';
import '../certificates/data/certificates_repo.dart';

/// One lesson. Video resumes from the saved position and reports progress
/// back to the server; other types open their content and mark complete.
class LessonScreen extends StatefulWidget {
  const LessonScreen({super.key, required this.lesson, this.siblings = const []});

  final Lesson lesson;

  /// The course's lessons in order, so the player can move to the previous or
  /// next one (spec S20). Empty when the player was opened without a course
  /// around it.
  final List<Lesson> siblings;

  @override
  State<LessonScreen> createState() => _LessonScreenState();
}

class _LessonScreenState extends State<LessonScreen> with WidgetsBindingObserver {
  bool _completed = false;
  bool _saving = false;
  final Set<int> _seen = {};
  int _dur = 0;
  int _playerDur = 0; // length the player itself reports
  int _sinceSave = 0;
  Timer? _fallback;
  bool _noTracking = false;

  int get _pct => RemoteUi.limit('lesson_watch_percent', 85).round().clamp(1, 85);
  int get _required => (_dur * _pct / 100).ceil();
  bool get _isVideo => lesson.type == 'video';
  // Seconds inside the duration the SERVER uses (so the tick, the label and the lock agree).
  int get _have => _dur <= 0 ? 0 : _seen.where((x) => x < _dur).length;
  Future<String>? _urlFuture;
  bool _srvDur = false;
  bool _flushing = false;
  bool get _canComplete =>
      !_isVideo || (_dur > 0 && _have >= _required);
  int get _shownPct => _dur <= 0 ? 0 : (_have * 100 ~/ _dur).clamp(0, 100);

  // Real watch time: only seconds actually played count. Skipping ahead does
  // not credit the skipped part; pauses and replays add nothing. Progress is
  // sent to the server every 10 s (and kept there), so closing the app keeps it.
  int? _lastPos;
  DateTime? _lastAt;
  final Set<int> _pending = {};

  /// Watched seconds the server has not accepted yet are also kept on the
  /// device, so a lost connection does not throw away honest watch time.
  String get _pendingKey => 'watch_pending_${lesson.id}';

  Future<void> _savePending() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (_pending.isEmpty) {
        await p.remove(_pendingKey);
      } else {
        await p.setStringList(
            _pendingKey, [for (final x in _pending) '$x']);
      }
    } catch (_) {}
  }

  Future<void> _loadPending() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final x in p.getStringList(_pendingKey) ?? const <String>[]) {
        final v = int.tryParse(x);
        if (v != null) _pending.add(v);
      }
    } catch (_) {}
  }
  Timer? _flushTimer;
  bool _serverTracking = true;
  bool _admin = false;
  // Watching that cannot be saved is invisible until the student presses
  // "complete" and is told they only watched part of it.
  int _watchFails = 0;
  bool _watchWarned = false;

  void _onTick(int pos, int dur) {
    if (dur >= 10) _playerDur = dur;
    if (dur > 0 && !_srvDur) _dur = dur;
    // The stored lesson length can be longer than the real video (then the
    // bar never reaches the end). Trust the player when it is only a little
    // shorter (up to 20%); same rule as the server (SQL part53).
    if (_srvDur && _playerDur >= 10 && _dur > 0 && _playerDur < _dur && _playerDur >= (_dur * 0.8).floor()) {
      _dur = _playerDur;
    }
    if (pos == _lastPos) return;
    final now = DateTime.now();
    var added = false;
    final lp = _lastPos;
    final la = _lastAt;
    if (lp != null && la != null) {
      final gapMs = now.difference(la).inMilliseconds;
      final step = pos - lp;
      // Played continuously: position moved forward no faster than 2.5x real time.
      if (step > 0 && gapMs > 0 && gapMs < 15000 && step <= (gapMs / 1000 * 2.5).ceil() + 1) {
        for (var p = lp + 1; p <= pos; p++) {
          if (_seen.add(p)) {
            _pending.add(p);
            added = true;
          }
        }
      }
    }
    if (_seen.add(pos)) {
      _pending.add(pos);
      added = true;
    }
    _lastPos = pos;
    _lastAt = now;
    if (added && mounted) {
      _sinceSave++;
      if (_sinceSave >= 5) {
        _sinceSave = 0;
        CoursesRepository.saveProgress(lesson.id, positionSeconds: pos).catchError((_) {});
      }
      setState(() {});
    }
  }

  String _rangesText(Iterable<int> secs) {
    final l = secs.toList()..sort();
    final parts = <String>[];
    var i = 0;
    while (i < l.length) {
      var j = i;
      while (j + 1 < l.length && l[j + 1] == l[j] + 1) {
        j++;
      }
      parts.add('[${l[i]},${l[j] + 1})');
      i = j + 1;
    }
    return '{${parts.join(',')}}';
  }

  /// Sends the newly watched seconds; the server decides completion.
  Future<void> _flushWatch() async {
    if (!_isVideo || !_serverTracking || _pending.isEmpty || _admin || _flushing) return;
    _flushing = true;
    try {
      // Small chunks (max 12 s each) so the server's anti-cheat speed check never rejects honest time.
      for (var i = 0; i < 40 && _pending.isNotEmpty; i++) {
        final l = _pending.toList()..sort();
        final sent = l.take(12).toSet();
        final r = await Supabase.instance.client.rpc('record_watch', params: {
          'p_lesson': lesson.id,
          'p_ranges': _rangesText(sent),
          'p_duration': _playerDur >= 10 ? _playerDur : _dur,
        });
        _pending.removeAll(sent);
        _watchFails = 0;
        _watchWarned = false;
        if (r is Map) {
          final d = (r['duration'] as num?)?.toInt() ?? 0;
          if (d > 0 && d != _dur && !(_playerDur >= 10 && _playerDur < d && _playerDur >= (d * 0.8).floor())) {
            _dur = d;
            _srvDur = true;
            if (mounted) setState(() {});
          } else if (d > 0) {
            _srvDur = true;
          }
          if (r['done'] == true && !_completed && mounted) {
            setState(() => _completed = true);
          }
        }
      }
    } catch (e) {
      final m = '$e';
      if (m.contains('record_watch') && (m.contains('PGRST202') || m.contains('Could not find'))) {
        _serverTracking = false; // SQL part40 not run yet: old client-side rule
      } else if (isOfflineError(e)) {
        // Three flushes in a row is half a minute of watching the server never
        // got. Say so now instead of at the end, when the student presses
        // complete and is told they only watched part of what they watched.
        _watchFails++;
        if (_watchFails >= 3 && !_watchWarned) {
          _watchWarned = true;
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(S.of(context).t('no_internet'))));
          }
        }
      }
    } finally {
      _flushing = false;
      _savePending();
    }
  }

  Future<void> _restoreWatch() async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null || !_isVideo) return;
      final r = await Supabase.instance.client
          .from('lesson_watch')
          .select('seen,duration')
          .eq('lesson_id', lesson.id)
          .eq('user_id', uid)
          .maybeSingle();
      if (r == null || !mounted) return;
      for (final m in RegExp(r'\[(\d+),(\d+)\)').allMatches('${r['seen']}')) {
        final a = int.parse(m.group(1)!);
        final b = int.parse(m.group(2)!);
        for (var x = a; x < b && x < 100000; x++) {
          _seen.add(x);
        }
      }
      final d = (r['duration'] as num?)?.toInt() ?? 0;
      if (d > 0) {
        _dur = d;
        _srvDur = true;
      }
      setState(() {});
    } catch (_) {}
  }

  /// Players that cannot report play time: count seconds on screen against
  /// the lesson duration (or 2 minutes when none is set).
  void _startFallback() {
    if (_noTracking || !_isVideo) return;
    _noTracking = true;
    _dur = (lesson.durationSeconds ?? 0) > 0 ? (lesson.durationSeconds! > 720 ? 720 : lesson.durationSeconds!) : 120;
    var n = 0;
    _fallback = Timer.periodic(const Duration(seconds: 1), (_) => _onTick(n++, _dur));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flushWatch();
  }

  Lesson get lesson => widget.lesson;

  Lesson? get _prevLesson {
    final sib = widget.siblings;
    if (sib.length < 2) return null;
    final i = sib.indexWhere((x) => x.id == widget.lesson.id);
    if (i <= 0) return null;
    final p = sib[i - 1];
    return p.accessible ? p : null;
  }

  Lesson? get _nextLesson {
    final sib = widget.siblings;
    if (sib.length < 2) return null;
    final i = sib.indexWhere((x) => x.id == widget.lesson.id);
    if (i < 0 || i >= sib.length - 1) return null;
    final n = sib[i + 1];
    return n.accessible ? n : null;
  }

  void _goTo(Lesson l) {
    Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (_) => LessonScreen(lesson: l, siblings: widget.siblings)));
  }

  bool get _locked => _isVideo && !_completed && !_admin;
  String get _lockedText => S.of(context)
      .t('lesson_locked_video')
      .replaceAll('{p}', '$_pct')
      .replaceAll('{s}', '$_shownPct');

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fallback?.cancel();
    _flushTimer?.cancel();
    _flushWatch();
    _savePending();
    WidgetsBinding.instance.addPostFrameCallback((_) => aiFabHidden.value--);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _completed = lesson.completed;
    AdminRepository.isAdmin().then((v) {
      if (mounted) setState(() => _admin = v);
    }).catchError((_) {});
    _restoreWatch();
    _loadPending().then((_) {
      if (mounted) _flushWatch();
    });
    _flushTimer = Timer.periodic(const Duration(seconds: 10), (_) => _flushWatch());
    WidgetsBinding.instance.addPostFrameCallback((_) => aiFabHidden.value++);
    _touchProgress();
  }

  /// Record that the student opened this lesson (drives "continue learning").
  void _touchProgress() {
    CoursesRepository.saveProgress(
      lesson.id,
      positionSeconds: lesson.positionSeconds,
    ).catchError((_) {});
  }

  Future<void> _markComplete() async {
    setState(() => _saving = true);
    try {
      await _flushWatch();
      if (_completed) return;
      await CoursesRepository.saveProgress(lesson.id,
          completed: true, watchedSeconds: _isVideo ? _seen.length : null);
      if (!mounted) return;
      setState(() => _completed = true);
      _issueCertificateIfDone();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(_isVideo
                ? '${S.of(context).t('watch_required')} $_pct%'
                : S.of(context).t('generic_error'))),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Finishing the last lesson hands the student their certificate right
  /// away instead of only the next time they open the course page.
  Future<void> _issueCertificateIfDone() async {
    try {
      final mine = await CoursesRepository.fetchMyCourses(fresh: true);
      final done = mine.any((c) =>
          c.id == lesson.courseId && (c.progressPercent ?? 0) >= 100);
      if (!done) return;
      final details =
          await CoursesRepository.fetchCourseDetails(lesson.courseId);
      final cert = await CertificatesRepository.ensureIssued(details);
      if (cert == null || !mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(S.of(context).t('cert_ready'))));
    } catch (_) {}
  }

  Future<void> _openExternal(String url) async {
    final resolved = await resolveStorageUrl(url);
    if (!mounted) return;
    // A private document is read by the app itself and drawn on the device;
    // a video or page link opens in the in-app player.
    if (canShowInsideApp(resolved)) {
      openAttachment(context, url: resolved, title: lesson.title);
      return;
    }
    final low = resolved.toLowerCase();
    if (low.contains('.doc') ||
        low.contains('.ppt') ||
        low.contains('.xls') ||
        low.contains('.zip')) {
      openAttachment(context, url: resolved, title: lesson.title);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => InAppPlayerScreen(url: resolved, title: lesson.title)));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(lesson.title,
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_prevLesson != null || _nextLesson != null) ...[
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _prevLesson == null
                          ? null
                          : () => _goTo(_prevLesson!),
                      icon: Icon(
                          Directionality.of(context) == TextDirection.rtl
                              ? Icons.chevron_right
                              : Icons.chevron_left),
                      label: Text(s.t('prev_lesson'),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _nextLesson == null
                          ? null
                          : () => _goTo(_nextLesson!),
                      icon: Icon(
                          Directionality.of(context) == TextDirection.rtl
                              ? Icons.chevron_left
                              : Icons.chevron_right),
                      label: Text(s.t('next_lesson'),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
              ],
              _completed
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(s.t('completed'),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                )
              : SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed:
                        (_saving || !_canComplete) ? null : _markComplete,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check),
                    label: Text(_canComplete
                        ? s.t('mark_complete')
                        : '${s.t('watch_required')} $_pct% ($_shownPct%)'),
                  ),
                ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          _buildBody(s),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(lesson.title,
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                if (lesson.content.isNotEmpty && lesson.type != 'text') ...[
                  const SizedBox(height: 12),
                  LessonDescription(text: lesson.content),
                ],
                const SizedBox(height: 16),
                LessonFiles(lessonId: lesson.id),
                LessonExamCard(lessonId: lesson.id, locked: _locked, lockedText: _lockedText),
                LessonAssignmentCard(lessonId: lesson.id, locked: _locked, lockedText: _lockedText),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(S s) {
    switch (lesson.type) {
      case 'video':
        final url = lesson.mediaUrl;
        if (url == null || url.isEmpty) return Padding(padding: const EdgeInsets.all(16), child: Text(s.t('no_content')));
        _urlFuture ??= url.startsWith('storage://')
            ? resolveStorageUrl(url, seconds: kLessonMediaUrlSeconds)
            : SynchronousFuture<String>(url);
        return FutureBuilder<String>(
          future: _urlFuture,
          builder: (context, snap) {
            final resolved = snap.data;
            if (resolved == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (!isDirectVideoUrl(resolved)) {
              return AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.zero,
                  child: InAppWebPlayer(
                      url: resolved,
                      startAt: lesson.positionSeconds,
                      onTick: _onTick,
                      onNoTracking: _startFallback),
                ),
              );
            }
            return _VideoLesson(
              key: ValueKey(lesson.id),
              source: url,
              url: resolved,
              startAtSeconds: lesson.positionSeconds,
              onTick: _onTick,
              onProgress: (seconds, done) {
                CoursesRepository.saveProgress(
                  lesson.id,
                  positionSeconds: seconds,
                ).catchError((_) {});
              },
            );
          },
        );
      case 'text':
        return Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
            child: Text(lesson.content.trim().isEmpty ? s.t('no_content') : lesson.content));
      case 'pdf':
      case 'document':
      case 'presentation':
      case 'audio':
      case 'link':
        final url = lesson.mediaUrl;
        if (url == null || url.isEmpty) return Padding(padding: const EdgeInsets.all(16), child: Text(s.t('no_content')));
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
          child: SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => _openExternal(url),
            icon: const Icon(Icons.open_in_new),
            label: Text(s.t(lesson.type == 'link' ? 'open_link' : 'open_file')),
          ),
        ));
      default:
        // live, quiz, assignment: their stages come later.
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(s.t('lesson_type_coming')),
          ),
        );
    }
  }
}

class _VideoLesson extends StatefulWidget {
  const _VideoLesson({
    super.key,
    required this.source,
    required this.url,
    required this.startAtSeconds,
    required this.onProgress,
    required this.onTick,
  });

  /// The stored reference (`storage://bucket/path`), kept so the signed URL
  /// can be renewed while the video plays.
  final String source;

  final String url;
  final int startAtSeconds;
  final void Function(int seconds, bool done) onProgress;
  final void Function(int position, int duration) onTick;

  @override
  State<_VideoLesson> createState() => _VideoLessonState();
}

class _VideoLessonState extends State<_VideoLesson> {
  /// Playback speed (spec S20). The player keeps it for this lesson only.
  double _speed = 1;
  static const List<double> _speeds = [1, 1.25, 1.5, 2];
  late VideoPlayerController _controller;
  bool _ready = false;
  bool _failed = false;
  Timer? _saveTimer;

  // The signed URL expires; renew it before it does, while the video plays.
  static const Duration _renewWindow = Duration(minutes: 10);
  DateTime _expiresAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _renewTimer;
  bool _renewing = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    _init();
  }

  Future<void> _init() async {
    try {
      await _controller.initialize();
      if (widget.startAtSeconds > 0) {
        await _controller.seekTo(Duration(seconds: widget.startAtSeconds));
      }
      if (!mounted) return;
      setState(() => _ready = true);
      _controller.addListener(_onTick);
      _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
      if (widget.source.startsWith('storage://')) {
        _expiresAt = DateTime.now().add(
            const Duration(seconds: kLessonMediaUrlSeconds));
        _renewTimer = Timer.periodic(const Duration(minutes: 1), (_) {
          if (DateTime.now().add(_renewWindow).isAfter(_expiresAt)) _renew();
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  /// Mints a fresh signed URL and hands playback to a new controller at the
  /// same position, so a long video does not stop when the URL expires. The old
  /// controller keeps drawing the picture until the new one is ready, and stays
  /// in place if the renewal fails, so the screen never goes blank.
  Future<void> _renew() async {
    if (_renewing || !_ready) return;
    _renewing = true;
    try {
      final fresh = await resolveStorageUrl(widget.source,
          seconds: kLessonMediaUrlSeconds);
      if (!mounted) return;
      final old = _controller;
      final position = old.value.position;
      final wasPlaying = old.value.isPlaying;
      final next = VideoPlayerController.networkUrl(Uri.parse(fresh));
      await next.initialize();
      if (!mounted) {
        await next.dispose();
        return;
      }
      await next.seekTo(position);
      await next.setPlaybackSpeed(_speed);
      old.removeListener(_onTick);
      _controller = next;
      _expiresAt = DateTime.now()
          .add(const Duration(seconds: kLessonMediaUrlSeconds));
      setState(() {});
      _controller.addListener(_onTick);
      if (wasPlaying) await _controller.play();
      // Let the rebuilt frame draw the new controller before the old one goes:
      // disposing it while it is still in the tree throws.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.dispose();
      });
    } catch (_) {
      // Stay on the old URL and try again on the next tick.
    } finally {
      _renewing = false;
    }
  }

  void _onTick() {
    if (!mounted) return;
    setState(() {});
    final value = _controller.value;
    final total = value.duration.inSeconds;
    if (value.isPlaying && total > 0) {
      widget.onTick(value.position.inSeconds, total);
    }
  }

  void _save() {
    if (!_ready) return;
    widget.onProgress(_controller.value.position.inSeconds, false);
  }

  @override
  void dispose() {
    _renewTimer?.cancel();
    _saveTimer?.cancel();
    _save();
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  String _format(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = d.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Text(S.of(context).t('generic_error'));
    }
    if (!_ready) {
      return const AspectRatio(
        aspectRatio: 16 / 9,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final value = _controller.value;
    return Column(
      children: [
        AspectRatio(
          aspectRatio: _controller.value.aspectRatio,
          child: VideoPlayer(_controller),
        ),
        VideoProgressIndicator(_controller, allowScrubbing: true),
        Row(
          children: [
            IconButton(
              icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),
              onPressed: () {
                setState(() {
                  value.isPlaying ? _controller.pause() : _controller.play();
                });
              },
            ),
            Text('${_format(value.position)} / ${_format(value.duration)}'),
            const Spacer(),
            TextButton(
              onPressed: () {
                final i = _speeds.indexOf(_speed);
                final next = _speeds[(i + 1) % _speeds.length];
                setState(() => _speed = next);
                _controller.setPlaybackSpeed(next);
              },
              child: Text('${_speed}x'),
            ),
          ],
        ),
      ],
    );
  }
}
