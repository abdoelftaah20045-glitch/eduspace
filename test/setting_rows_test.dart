import 'package:eduspace_app/core/remote_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The tenant settings arrive as JSON written by the admin panel. One malformed
/// item used to throw inside the load loop, and the catch around that loop then
/// dropped every setting after it: a bad FAQ entry could cost the reader their
/// branding, limits and home blocks for that session.
void main() {
  test('rows come back in order', () {
    final rows = RemoteUi.settingRows([
      {'q': 'a'},
      {'q': 'b'},
    ]);
    expect(rows.map((r) => r['q']).toList(), ['a', 'b']);
  });

  test('an item that is not a map is dropped, the rest stay', () {
    final rows = RemoteUi.settingRows([
      {'q': 'a'},
      'oops',
      42,
      null,
      {'q': 'b'},
    ]);
    expect(rows.map((r) => r['q']).toList(), ['a', 'b']);
  });

  test('a missing or non-list value is no rows at all', () {
    expect(RemoteUi.settingRows(null), isEmpty);
    expect(RemoteUi.settingRows('not a list'), isEmpty);
    expect(RemoteUi.settingRows({'items': 1}), isEmpty);
  });

  test('an empty list is empty', () {
    expect(RemoteUi.settingRows(const []), isEmpty);
  });
}
