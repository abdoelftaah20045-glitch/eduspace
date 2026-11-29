import 'dart:io';

/// Keeps a cache folder under [maxBytes]: when it is full the oldest files
/// (by last change) are deleted first, down to 80% of the limit.
Future<void> pruneCacheDir(Directory d, int maxBytes) async {
  try {
    if (!d.existsSync()) return;
    final files = <File>[];
    var total = 0;
    for (final e in d.listSync()) {
      if (e is File) {
        files.add(e);
        total += e.lengthSync();
      }
    }
    if (total <= maxBytes) return;
    files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    for (final f in files) {
      if (total <= maxBytes * 0.8) break;
      total -= f.lengthSync();
      f.deleteSync();
    }
  } catch (_) {}
}
