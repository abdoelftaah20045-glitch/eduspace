import 'package:eduspace_app/core/offline_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The downloads screen shows what the app saved. Android clears an app's
/// storage when the device runs out of space, so a saved row can outlive its
/// file: those rows must not be listed as downloads.
void main() {
  Map<String, dynamic> row(String id, String path) =>
      {'id': id, 'name': '$id.pdf', 'path': path, 'size': 10};

  test('a row whose file is still there is kept', () {
    final out = liveOfflineEntries([row('a', '/x/a.pdf')], (_) => true);
    expect(out.length, 1);
    expect(out.first['id'], 'a');
  });

  test('a row whose file is gone is dropped', () {
    final out = liveOfflineEntries([row('a', '/x/a.pdf')], (_) => false);
    expect(out, isEmpty);
  });

  test('only the missing one goes, and the order stays', () {
    final out = liveOfflineEntries(
      [row('a', '/x/a.pdf'), row('b', '/x/b.pdf'), row('c', '/x/c.pdf')],
      (p) => p != '/x/b.pdf',
    );
    expect(out.map((e) => e['id']).toList(), ['a', 'c']);
  });

  test('a row with no path or a non-text path is dropped', () {
    final out = liveOfflineEntries([
      {'id': 'a', 'name': 'a.pdf'},
      {'id': 'b', 'name': 'b.pdf', 'path': 7},
      {'id': 'c', 'name': 'c.pdf', 'path': ''},
    ], (_) => true);
    expect(out, isEmpty);
  });

  test('an empty list stays empty', () {
    expect(liveOfflineEntries([], (_) => true), isEmpty);
  });
}
