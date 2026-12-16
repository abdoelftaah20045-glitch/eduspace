import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'storage_urls.dart';

/// Lesson files saved on the device so they open without internet.
class OfflineStore {
  OfflineStore._();

  static const _key = 'offline_files_v1';

  static Future<List<Map<String, dynamic>>> list() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return [];
    List<Map<String, dynamic>> rows;
    try {
      rows = [
        for (final e in jsonDecode(raw) as List) Map<String, dynamic>.from(e)
      ];
    } catch (_) {
      return [];
    }
    final live = liveOfflineEntries(rows, (path) {
      try {
        return File(path).existsSync();
      } catch (_) {
        return false;
      }
    });
    // A row whose file is gone (the system clears app storage when space runs
    // out) used to stay listed as a download that opens nothing. Drop it and
    // write the shorter list back so the screen never counts a file it cannot
    // open.
    if (live.length != rows.length) {
      try {
        await p.setString(_key, jsonEncode(live));
      } catch (_) {}
    }
    return live;
  }

  static Future<void> _save(List<Map<String, dynamic>> l) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(l));
  }

  /// Local path for a remote file id, or null when not downloaded.
  static Future<String?> localPath(String id) async {
    for (final e in await list()) {
      if (e['id'] == id) {
        final path = e['path'] as String?;
        if (path != null && File(path).existsSync()) return path;
      }
    }
    return null;
  }

  static Future<String> download(
      {required String id, required String name, required String url}) async {
    final resolved = await resolveStorageUrl(url);
    final dir = await getApplicationDocumentsDirectory();
    final safe = name.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final file = File('${dir.path}/offline_${id}_$safe');
    // Written to a .part file and renamed only once it is whole. A download
    // that died halfway used to leave a half file at the final path, and a
    // server that closed the connection early looked exactly like a finished
    // download, so the book opened broken and was listed as saved.
    final part = File('${file.path}.part');
    // A download the system killed left its part behind, and nothing else
    // would ever look at it again.
    await _sweepStaleParts(dir, part.path);
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(resolved));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('status ${res.statusCode}');
      }
      final out = part.openWrite();
      // pipe() closes the sink only when the stream ends normally. A dropped
      // connection returns with the sink still open, which kept the file
      // handle for the life of the app and left the half file undeletable on
      // some devices, so the sink is closed here on both paths.
      try {
        await res.pipe(out);
      } finally {
        try {
          await out.flush();
        } catch (_) {}
        try {
          await out.close();
        } catch (_) {}
      }
      final expected = res.contentLength;
      final got = await part.length();
      if (expected > 0 && got != expected) {
        throw HttpException('incomplete download ($got of $expected bytes)');
      }
      if (await file.exists()) await file.delete();
      await part.rename(file.path);
    } catch (e) {
      // Nothing half-written stays behind.
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close();
    }
    final l = await list();
    // The file name carries the display name, so a renamed file downloads to a
    // new path and the old copy was left on the device forever.
    for (final e in l.where((e) => e['id'] == id)) {
      final old = e['path'];
      if (old is String && old != file.path) {
        try {
          await File(old).delete();
        } catch (_) {}
      }
    }
    l.removeWhere((e) => e['id'] == id);
    l.add({
      'id': id,
      'name': name,
      'path': file.path,
      'size': await file.length(),
      'at': DateTime.now().toIso8601String(),
    });
    await _save(l);
    return file.path;
  }

  static Future<void> remove(String id) async {
    final l = await list();
    for (final e in l.where((e) => e['id'] == id)) {
      final path = e['path'] as String;
      try {
        await File(path).delete();
      } catch (_) {}
      // A part file for the same book is not a download, but it is ours.
      try {
        final part = File('$path.part');
        if (await part.exists()) await part.delete();
      } catch (_) {}
    }
    l.removeWhere((e) => e['id'] == id);
    await _save(l);
  }

  /// Deletes part files a killed download left in the documents folder.
  static Future<void> _sweepStaleParts(Directory dir, String keep) async {
    try {
      final now = DateTime.now();
      await for (final e in dir.list()) {
        if (e is! File) continue;
        DateTime modified;
        try {
          modified = await e.lastModified();
        } catch (_) {
          continue;
        }
        if (!isStalePartFile(
            path: e.path, modified: modified, now: now, currentPart: keep)) {
          continue;
        }
        try {
          await e.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}

/// A part file the download that owned it never got to finish.
///
/// A dropped connection deletes its own part, but a force-stop or a reboot
/// does not run that code: the leftover is invisible on the downloads screen
/// and would sit on the device forever. A part still being written is touched
/// as it grows, so one older than an hour with nothing working on it is dead.
bool isStalePartFile({
  required String path,
  required DateTime modified,
  required DateTime now,
  String? currentPart,
}) {
  if (currentPart != null && path == currentPart) return false;
  final name = path.split(Platform.pathSeparator).last;
  if (!name.startsWith('offline_') || !name.endsWith('.part')) return false;
  return now.difference(modified) > const Duration(hours: 1);
}

/// The rows whose file is still on the device, in the order they were saved.
///
/// Kept separate from the SharedPreferences read so the rule can be tested
/// without a device: a saved file that no longer exists is not a download.
List<Map<String, dynamic>> liveOfflineEntries(
    List<Map<String, dynamic>> rows, bool Function(String path) exists) {
  final out = <Map<String, dynamic>>[];
  for (final e in rows) {
    final path = e['path'];
    if (path is! String || path.isEmpty) continue;
    if (!exists(path)) continue;
    out.add(e);
  }
  return out;
}
