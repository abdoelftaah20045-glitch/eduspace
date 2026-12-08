import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'chunked_upload.dart';
import 'youtube_channel.dart';

/// A failed upload, named so the screen can say what went wrong in the admin's
/// own language instead of showing him a raw exception.
///
/// [code] is one of: not_connected, invalid_grant, not_admin, not_configured,
/// quota, rejected, lost, http.
class YoutubeUploadError implements Exception {
  const YoutubeUploadError(this.code, [this.detail = '']);

  final String code;
  final String detail;

  @override
  String toString() => detail.isEmpty ? code : '$code ($detail)';
}

/// One resumable upload of a video file to the organization's YouTube channel.
///
/// Google's resumable protocol, so a big file is never held in memory and a
/// dropped connection carries on from the byte the server acknowledges:
/// - POST upload/youtube/v3/videos?uploadType=resumable returns a session
///   address in the Location header;
/// - each PUT sends one slice with Content-Range, and 308 means "keep going";
/// - 200/201 carries the new video id, which is what the lesson stores;
/// - after a failure the session can be asked what it already has, and the
///   upload resumes there instead of starting the file again.
///
/// The access token comes from the youtube-oauth function and lives only in
/// this object for the length of the upload. The refresh token never leaves the
/// server, and the client secret is never in the app at all.
class YoutubeUpload implements ResumableTransfer {
  YoutubeUpload({
    required this.file,
    required this.title,
    this.description = '',
    this.onProgress,
    this.sliceBytes = 8 * 1024 * 1024,
  });

  final File file;
  final String title;
  final String description;
  final void Function(UploadProgress progress)? onProgress;

  /// Google wants a multiple of 256 KB, and 8 MB keeps each request small on a
  /// phone connection while still finishing a long video in few round trips.
  final int sliceBytes;

  /// The id YouTube returned, once the last slice landed.
  String? videoId;

  http.Client? _client;
  Uri? _session;
  String _token = '';
  int _total = 0;
  int _sent = 0;
  int _stalls = 0;
  bool _cancelled = false;
  bool _done = false;

  bool get cancelled => _cancelled;
  bool get finished => _done;

  /// What lessons.media_url stores. The same shape a pasted YouTube link has,
  /// so the player and the quiz importer keep working unchanged.
  String? get watchUrl =>
      videoId == null ? null : 'https://www.youtube.com/watch?v=$videoId';

  String get _mime => ChunkedUpload.mimeFor(file.path);

  /// Starts a fresh upload: a new access token, a new session, every slice.
  @override
  Future<void> start() async {
    _cancelled = false;
    _done = false;
    _sent = 0;
    _stalls = 0;
    videoId = null;
    _session = null;
    _client = http.Client();
    _total = await file.length();
    if (_total <= 0) throw const YoutubeUploadError('rejected', 'empty file');
    _token = await _accessToken();
    await _guard(() async {
      await _openSession();
      await _sendSlices();
    });
  }

  /// Carries on after a failure. If Google has forgotten the session it starts
  /// again and says so through the progress callback resetting, rather than
  /// skipping bytes and producing a broken video.
  @override
  Future<void> resume() async {
    if (_session == null || _total <= 0) return start();
    _cancelled = false;
    _done = false;
    _stalls = 0;
    _client ??= http.Client();
    await _guard(() async {
      final session = _session!;
      final req = http.Request('PUT', session)
        ..headers.addAll({
          'Authorization': 'Bearer $_token',
          'Content-Length': '0',
          'Content-Range': 'bytes */$_total',
        })
        ..bodyBytes = const [];
      final res = await _client!.send(req);
      final text = await res.stream.bytesToString();
      if (res.statusCode == 200 || res.statusCode == 201) {
        videoId = _idOf(text);
        if (videoId == null) {
          throw const YoutubeUploadError('lost', 'no video id');
        }
        _sent = _total;
        _done = true;
        onProgress?.call(UploadProgress(_total, _total));
        return;
      }
      if (res.statusCode == 404 || res.statusCode == 410) {
        // Google drops an unused session after about a day. Starting over is
        // the honest answer; continuing would send the wrong bytes.
        _session = null;
        _sent = 0;
        await start();
        return;
      }
      if (res.statusCode == 308) {
        _sent = _acknowledged(res.headers['range'], 0);
        onProgress?.call(UploadProgress(_sent, _total));
        return _sendSlices();
      }
      throw _httpError(res.statusCode, text);
    });
  }

  /// Stops sending. Google has no call to delete a resumable session, so the
  /// session is abandoned and expires on its own; no video appears on the
  /// channel until the last slice is in, so nothing half-uploaded shows up.
  @override
  Future<void> cancel() async {
    _cancelled = true;
    try {
      _client?.close();
    } catch (_) {
      // Nothing to do: the request in flight fails and the caller stops.
    }
    _client = null;
  }

  Future<void> _guard(Future<void> Function() body) async {
    try {
      await body();
    } catch (_) {
      if (_cancelled) throw const UploadCancelled();
      rethrow;
    }
  }

  Future<String> _accessToken() async {
    Map<String, dynamic> r;
    try {
      r = await YoutubeChannel.token();
    } catch (_) {
      throw const YoutubeUploadError('not_configured');
    }
    final t = '${r['access_token'] ?? ''}';
    if (t.isNotEmpty) return t;
    final e = '${r['error'] ?? ''}'.trim();
    if (e.isEmpty) throw const YoutubeUploadError('not_configured');
    throw YoutubeUploadError(e);
  }

  Future<void> _openSession() async {
    final t = _clean(title, 100);
    final body = jsonEncode({
      'snippet': {
        'title': t.isEmpty ? _clean(_baseName(file.path), 100) : t,
        'description': _clean(description, 5000),
      },
      // Unlisted on purpose: the lesson plays it through the app, and it should
      // not sit in the channel's public list.
      'status': {'privacyStatus': 'unlisted'},
    });
    final req = http.Request(
        'POST',
        Uri.parse('https://www.googleapis.com/upload/youtube/v3/videos'
            '?uploadType=resumable&part=snippet,status'))
      ..headers.addAll({
        'Authorization': 'Bearer $_token',
        'Content-Type': 'application/json; charset=UTF-8',
        'X-Upload-Content-Length': '$_total',
        'X-Upload-Content-Type': _mime,
      })
      ..bodyBytes = utf8.encode(body);
    final res = await _client!.send(req);
    final text = await res.stream.bytesToString();
    if (res.statusCode >= 300) throw _httpError(res.statusCode, text);
    final loc = (res.headers['location'] ?? '').trim();
    if (loc.isEmpty) throw const YoutubeUploadError('lost', 'no session');
    _session = Uri.parse(loc);
  }

  Future<void> _sendSlices() async {
    final session = _session;
    if (session == null) throw const YoutubeUploadError('lost', 'no session');
    final raf = await file.open();
    try {
      while (_sent < _total) {
        if (_cancelled) throw const UploadCancelled();
        await raf.setPosition(_sent);
        final left = _total - _sent;
        final chunk = await raf.read(left < sliceBytes ? left : sliceBytes);
        if (chunk.isEmpty) break;
        final end = _sent + chunk.length - 1;
        final req = http.Request('PUT', session)
          ..headers.addAll({
            'Authorization': 'Bearer $_token',
            'Content-Length': '${chunk.length}',
            'Content-Range': 'bytes $_sent-$end/$_total',
            'Content-Type': _mime,
          })
          ..bodyBytes = chunk;
        final res = await _client!.send(req);
        final text = await res.stream.bytesToString();
        if (_cancelled) throw const UploadCancelled();
        if (res.statusCode == 308) {
          final got = _acknowledged(res.headers['range'], _sent + chunk.length);
          if (got <= _sent) {
            // The server stored nothing: retrying once is normal, retrying for
            // ever is not, so give up and let the admin retry by hand.
            _stalls++;
            if (_stalls >= 3) {
              throw const YoutubeUploadError('http', 'upload is not advancing');
            }
          } else {
            _stalls = 0;
          }
          _sent = got;
          onProgress?.call(UploadProgress(_sent, _total));
          continue;
        }
        if (res.statusCode == 200 || res.statusCode == 201) {
          videoId = _idOf(text);
          if (videoId == null) {
            throw const YoutubeUploadError('lost', 'no video id');
          }
          _sent = _total;
          onProgress?.call(UploadProgress(_total, _total));
          _done = true;
          return;
        }
        throw _httpError(res.statusCode, text);
      }
    } finally {
      await raf.close();
    }
  }

  YoutubeUploadError _httpError(int status, String body) {
    final reason = _reasonOf(body);
    if (status == 401) return YoutubeUploadError('invalid_grant', '$status');
    if (status == 403) {
      if (reason == 'quotaExceeded' ||
          reason == 'dailyLimitExceeded' ||
          reason == 'uploadLimitExceeded') {
        return YoutubeUploadError('quota', reason);
      }
      return YoutubeUploadError('rejected', reason.isEmpty ? '$status' : reason);
    }
    if (status == 400) {
      return YoutubeUploadError('rejected', reason.isEmpty ? '$status' : reason);
    }
    return YoutubeUploadError('http', '$status $reason'.trim());
  }

  /// The Range header of a 308 is "bytes=0-N": N is the last byte stored, so
  /// the next slice starts at N + 1.
  static int _acknowledged(String? range, int fallback) {
    if (range == null) return fallback;
    final eq = range.indexOf('=');
    if (eq < 0) return fallback;
    final dash = range.indexOf('-', eq);
    if (dash < 0) return fallback;
    final last = int.tryParse(range.substring(dash + 1).trim());
    if (last == null) return fallback;
    return last + 1;
  }

  static String _reasonOf(String body) {
    try {
      final m = jsonDecode(body);
      if (m is Map) {
        final err = m['error'];
        if (err is Map) {
          final errors = err['errors'];
          if (errors is List && errors.isNotEmpty) {
            final first = errors.first;
            if (first is Map && first['reason'] != null) {
              return '${first['reason']}';
            }
          }
          if (err['message'] != null) return '${err['message']}';
        }
      }
    } catch (_) {
      // Not JSON: the status code alone is the message.
    }
    return '';
  }

  static String? _idOf(String body) {
    try {
      final m = jsonDecode(body);
      if (m is Map && m['id'] != null) {
        final id = '${m['id']}'.trim();
        return id.isEmpty ? null : id;
      }
    } catch (_) {
      // A finished upload always answers with JSON; if it does not, the caller
      // treats it as lost rather than storing a wrong id.
    }
    return null;
  }

  /// YouTube refuses < and > in a title or description, and caps their length.
  static String _clean(String value, int max) {
    var v = value.replaceAll('<', '').replaceAll('>', '').trim();
    if (v.length > max) v = v.substring(0, max);
    return v;
  }

  static String _baseName(String path) {
    final slash = path.lastIndexOf('/');
    final name = slash < 0 ? path : path.substring(slash + 1);
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? name : name.substring(0, dot);
  }
}
