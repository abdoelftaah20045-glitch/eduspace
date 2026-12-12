import 'dart:io';

/// Keeps a cache folder under [maxBytes]: when it is full the oldest files
/// (by last change) are deleted first, down to 80% of the limit.
///
/// Every file call is awaited: the folder can hold hundreds of entries, and
/// doing the stat calls synchronously stalled the frame that happened to
/// trigger the prune (the image cache prunes mid-scroll).
Future<void> pruneCacheDir(Directory d, int maxBytes) async {
  try {
    if (!await d.exists()) return;
    final files = <File>[];
    var total = 0;
    await for (final e in d.list()) {
      if (e is File) {
        files.add(e);
        total += await e.length();
      }
    }
    if (total <= maxBytes) return;
    final changed = <File, DateTime>{};
    for (final f in files) {
      changed[f] = await f.lastModified();
    }
    files.sort((a, b) => changed[a]!.compareTo(changed[b]!));
    for (final f in files) {
      if (total <= maxBytes * 0.8) break;
      total -= await f.length();
      try {
        await f.delete();
      } catch (_) {
        // A file already gone or locked is not worth stopping the prune for.
      }
    }
  } catch (_) {}
}
