import 'dart:io';

import 'package:eduspace_app/core/cache_limit.dart';
import 'package:flutter_test/flutter_test.dart';

/// The cache folders are pruned on the fly while the app runs, so the rules
/// matter: stay under the limit, drop the oldest first, and leave a folder
/// that is already small alone.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cache_limit_test');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<File> write(String name, int bytes, DateTime at) async {
    final f = File('${dir.path}/$name');
    await f.writeAsBytes(List<int>.filled(bytes, 7));
    await f.setLastModified(at);
    return f;
  }

  test('a folder under the limit is left alone', () async {
    final a = await write('a', 100, DateTime(2026, 1, 1));
    final b = await write('b', 100, DateTime(2026, 1, 2));
    await pruneCacheDir(dir, 1000);
    expect(await a.exists(), isTrue);
    expect(await b.exists(), isTrue);
  });

  test('an over-full folder loses its oldest files first', () async {
    final old = await write('old', 400, DateTime(2026, 1, 1));
    final mid = await write('mid', 400, DateTime(2026, 1, 2));
    final fresh = await write('fresh', 400, DateTime(2026, 1, 3));
    await pruneCacheDir(dir, 800);
    // 1200 bytes against an 800 limit: the oldest goes, and the prune stops as
    // soon as it is back under 80 percent of the limit (640) - which one file
    // removal (800) already achieves.
    expect(await old.exists(), isFalse);
    expect(await mid.exists() || await fresh.exists(), isTrue);
    var total = 0;
    await for (final e in dir.list()) {
      if (e is File) total += await e.length();
    }
    expect(total, lessThanOrEqualTo(800));
  });

  test('a missing folder is not an error', () async {
    await pruneCacheDir(Directory('${dir.path}/nope'), 10);
  });
}
