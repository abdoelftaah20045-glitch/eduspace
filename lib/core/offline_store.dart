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
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(resolved));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('status ${res.statusCode}');
      }
      final sink = part.openWrite();
      await res.pipe(sink);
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
      try {
        await File(e['path'] as String).delete();
      } catch (_) {}
    }
    l.removeWhere((e) => e['id'] == id);
    await _save(l);
  }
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
