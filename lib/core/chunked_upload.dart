import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';

/// How far one upload has got. The count is what the server acknowledged, not
/// what we hoped to send, so a bar built from it never runs ahead of reality.
class UploadProgress {
  const UploadProgress(this.sent, this.total);
  final int sent;
  final int total;

  double get fraction => total <= 0 ? 0 : (sent / total).clamp(0.0, 1.0);
  int get percent => (fraction * 100).floor();
}

/// What the upload dialog drives. Slices to our own storage and a resumable
/// upload to YouTube look the same from the screen: it shows real progress,
/// cancels, and retries by resuming either one.
abstract class ResumableTransfer {
  Future<void> start();
  Future<void> resume();
  Future<void> cancel();
}

/// Raised when the user cancels, so callers can tell it apart from a failure.
class UploadCancelled implements Exception {
  const UploadCancelled();
  @override
  String toString() => 'upload cancelled';
}

/// One resumable upload to Supabase Storage, sent in slices.
///
/// Supabase implements the TUS resumable protocol at
/// /storage/v1/upload/resumable, so:
/// - only one slice is in memory at a time, which is what keeps a big file from
///   filling an old phone's memory;
/// - the progress is real, because the server acknowledges each slice;
/// - a dropped connection continues from the offset the server reports instead
///   of starting the whole file again;
/// - cancel deletes the session, so nothing half-written is left behind.
class ChunkedUpload implements ResumableTransfer {
  ChunkedUpload({
    required this.bucket,
    required this.path,
    required this.file,
    required this.contentType,
    this.onProgress,
    this.sliceBytes = 6 * 1024 * 1024,
  });

  final String bucket;
  final String path;
  final File file;
  final String contentType;
  final void Function(UploadProgress progress)? onProgress;
  final int sliceBytes;

  http.Client? _client;
  Uri? _session;
  int _sent = 0;
  bool _cancelled = false;
  bool _done = false;

  bool get cancelled => _cancelled;
  bool get finished => _done;

  /// What lessons.media_url stores for this file.
  String get storageRef => 'storage://$bucket/$path';

  String get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken ?? '';

  Map<String, String> get _headers => {
        'Authorization': 'Bearer $_token',
        'apikey': AppConfig.supabaseAnonKey,
        'Tus-Resumable': '1.0.0',
      };

  /// Opens the session and sends every slice. Throws on failure; call [resume]
  /// to carry on from where the server stopped.
  @override
  Future<void> start() async {
    _cancelled = false;
    _done = false;
    _sent = 0;
    _client = http.Client();
    final total = await file.length();
    final req = http.Request(
        'POST', Uri.parse('${AppConfig.supabaseUrl}/storage/v1/upload/resumable'))
      ..headers.addAll({
        ..._headers,
        'Upload-Length': '$total',
        'Upload-Metadata': _metadata(),
      })
      ..bodyBytes = const [];
    final res = await _client!.send(req);
    await res.stream.drain<void>();
    final loc = res.headers['location'];
    if (res.statusCode >= 300 || loc == null) {
      throw HttpException('upload session failed (${res.statusCode})');
    }
    _session = _resolve(loc);
    await _sendSlices();
  }

  /// Continues after a failure. If the server has forgotten the session it
  /// starts again and says so through the progress callback resetting, rather
  /// than skipping bytes and producing a broken file.
  @override
  Future<void> resume() async {
    if (_session == null) return start();
    _cancelled = false;
    _done = false;
    _client ??= http.Client();
    final head = http.Request('HEAD', _session!)..headers.addAll(_headers);
    final res = await _client!.send(head);
    await res.stream.drain<void>();
    final off = int.tryParse(res.headers['upload-offset'] ?? '');
    if (res.statusCode >= 300 || off == null) {
      _session = null;
      _sent = 0;
      return start();
    }
    _sent = off;
    await _sendSlices();
  }

  /// Stops the transfer and deletes the session so nothing half-written stays
  /// in the bucket.
  @override
  Future<void> cancel() async {
    _cancelled = true;
    final s = _session;
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
    if (s == null) return;
    final c = http.Client();
    try {
      final req = http.Request('DELETE', s)..headers.addAll(_headers);
      final res = await c.send(req);
      await res.stream.drain<void>();
    } catch (_) {
      // The object was never published; a leftover session expires on its own.
    } finally {
      c.close();
    }
  }

  String _metadata() {
    String b(String v) => base64Encode(utf8.encode(v));
    return 'bucketName ${b(bucket)},objectName ${b(path)},'
        'contentType ${b(contentType)}';
  }

  Uri _resolve(String loc) {
    final direct = Uri.tryParse(loc);
    if (direct != null && direct.isAbsolute) return direct;
    return Uri.parse('${AppConfig.supabaseUrl}/').resolve(loc);
  }

  Future<void> _sendSlices() async {
    final total = await file.length();
    final raf = await file.open();
    try {
      while (_sent < total) {
        if (_cancelled) throw const UploadCancelled();
        await raf.setPosition(_sent);
        final left = total - _sent;
        final chunk = await raf.read(left < sliceBytes ? left : sliceBytes);
        if (chunk.isEmpty) break;
        final req = http.Request('PATCH', _session!)
          ..headers.addAll({
            ..._headers,
            'Upload-Offset': '$_sent',
            'Content-Type': 'application/offset+octet-stream',
          })
          ..bodyBytes = chunk;
        final res = await _client!.send(req);
        await res.stream.drain<void>();
        if (_cancelled) throw const UploadCancelled();
        if (res.statusCode >= 300) {
          throw HttpException('slice at $_sent failed (${res.statusCode})');
        }
        _sent += chunk.length;
        onProgress?.call(UploadProgress(_sent, total));
      }
      _done = true;
    } finally {
      await raf.close();
    }
  }

  /// Content type from the file name, for the types lessons actually use.
  static String mimeFor(String fileName) {
    final n = fileName.toLowerCase();
    if (n.endsWith('.mp4') || n.endsWith('.m4v')) return 'video/mp4';
    if (n.endsWith('.webm')) return 'video/webm';
    if (n.endsWith('.mov')) return 'video/quicktime';
    if (n.endsWith('.mkv')) return 'video/x-matroska';
    if (n.endsWith('.mp3')) return 'audio/mpeg';
    if (n.endsWith('.m4a')) return 'audio/mp4';
    if (n.endsWith('.wav')) return 'audio/wav';
    if (n.endsWith('.pdf')) return 'application/pdf';
    if (n.endsWith('.doc')) return 'application/msword';
    if (n.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (n.endsWith('.ppt')) return 'application/vnd.ms-powerpoint';
    if (n.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
    if (n.endsWith('.png')) return 'image/png';
    return 'application/octet-stream';
  }
}
