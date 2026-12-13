import 'package:eduspace_app/features/discussion/author_label.dart';
import 'package:flutter_test/flutter_test.dart';

/// A student cannot read a classmate's profile row, so the embedded author
/// name can arrive empty. The line shows a neutral label instead of nothing.
void main() {
  test('a readable name is shown as it is', () {
    expect(authorLabel('Mona Ali', 'Member'), 'Mona Ali');
  });

  test('an empty name becomes the label', () {
    expect(authorLabel('', 'Member'), 'Member');
    expect(authorLabel(null, 'Member'), 'Member');
    expect(authorLabel('   ', 'Member'), 'Member');
  });

  test('a name keeps its inner spacing', () {
    expect(authorLabel('  Mona  Ali ', 'Member'), 'Mona  Ali');
  });
}
