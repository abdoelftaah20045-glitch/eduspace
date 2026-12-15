import 'package:eduspace_app/core/remote_ui.dart';
import 'package:eduspace_app/features/home/home_blocks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// `mergeHomeBlocks` is what decides the order of everything on Home: the admin
/// saves a list of blocks with an `at` (how many built-in sections come before
/// it), and this weaves them in. A mistake here is visible to every user on the
/// first screen, and none of it can be seen without a device, so the ordering
/// rules are pinned.
void main() {
  List<List<Widget>> sections(int n) => [
        for (var i = 0; i < n; i++) [SizedBox(key: ValueKey('s$i'))],
      ];

  List<String> blockIds(List<Widget> ws) => [
        for (final w in ws)
          if (w is HomeBlock) '${w.block['id']}'
      ];

  List<String> sectionKeys(List<Widget> ws) => [
        for (final w in ws)
          if (w is SizedBox) '${w.key}'
      ];

  tearDown(() {
    RemoteUi.homeBlocksSet = false;
    RemoteUi.homeBlocks = [];
  });

  test('the default layout keeps the hero first and drops the three real sections', () {
    // With no saved layout the app uses defaultHomeBlocks, which names d_best,
    // d_new and d_free - those are real Home sections already, so they must not
    // render twice.
    final out = mergeHomeBlocks(sections(2));
    expect(blockIds(out), ['d_hero', 'd_chips']);
    expect(sectionKeys(out), ['[<\'s0\'>]', '[<\'s1\'>]']);
    expect(out.first is HomeBlock, isTrue);
  });

  test('a saved block lands after the number of sections its `at` names', () {
    RemoteUi.homeBlocksSet = true;
    RemoteUi.homeBlocks = [
      {'id': 'x1', 'type': 'text', 'at': 1, 'body': 'hello'},
    ];
    final out = mergeHomeBlocks(sections(2));
    expect(blockIds(out), ['auto_hero', 'x1']);
    expect(out[0] is HomeBlock, isTrue); // auto hero on top
    expect(out[1] is SizedBox, isTrue); // section 0
    expect(out[2] is HomeBlock, isTrue); // x1 after it
    expect(out[3] is SizedBox, isTrue); // section 1
  });

  test('an `at` past the last section goes to the bottom, it does not crash', () {
    RemoteUi.homeBlocksSet = true;
    RemoteUi.homeBlocks = [
      {'id': 'x3', 'type': 'text', 'at': 99},
    ];
    final out = mergeHomeBlocks(sections(2));
    expect(blockIds(out), ['auto_hero', 'x3']);
    expect(out.last is HomeBlock, isTrue);
  });

  test('a disabled block renders nothing', () {
    RemoteUi.homeBlocksSet = true;
    RemoteUi.homeBlocks = [
      {'id': 'x2', 'type': 'text', 'at': 0, 'enabled': false},
    ];
    expect(blockIds(mergeHomeBlocks(sections(1))), ['auto_hero']);
  });

  test('banners and the categories block never render as their own block', () {
    RemoteUi.homeBlocksSet = true;
    RemoteUi.homeBlocks = [
      {'id': 'b1', 'type': 'banner', 'at': 0, 'image': 'https://x/y.jpg'},
      {'id': 'c1', 'type': 'categories', 'at': 0},
    ];
    expect(blockIds(mergeHomeBlocks(sections(1))), ['auto_hero']);
  });

  test('a saved hero means no second one is invented', () {
    RemoteUi.homeBlocksSet = true;
    RemoteUi.homeBlocks = [
      {'id': 'h1', 'type': 'hero', 'at': 0},
    ];
    expect(blockIds(mergeHomeBlocks(sections(1))), ['h1']);
  });

  test('a block type the app does not know still gets a slot, and renders nothing', () {
    // HomeBlock's switch falls through to SizedBox.shrink, so an old config or a
    // newer admin type must not take the rest of Home down with it.
    RemoteUi.homeBlocksSet = true;
    RemoteUi.homeBlocks = [
      {'id': 'z1', 'type': 'something_new', 'at': 0},
    ];
    expect(blockIds(mergeHomeBlocks(sections(1))), ['auto_hero', 'z1']);
  });
}
