import 'package:eduspace_app/features/admin/admin_books_review_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// `rightsOk` decides which imported books the auto-publish batch is allowed to
/// put in front of students. It is a licence gate, not a preference: a wrong
/// "true" publishes a book that may not be redistributed, and a wrong "false"
/// leaves a public-domain book stuck in review. Both are invisible in the UI, so
/// the rule is pinned here.
void main() {
  group('rightsOk accepts what may be redistributed', () {
    test('CC0 in its several spellings', () {
      expect(rightsOk('CC0 1.0', null, 'gutenberg'), isTrue);
      expect(rightsOk('cc0', null, 'gutenberg'), isTrue);
      expect(rightsOk('Public Domain Mark 1.0', '', 'x'), isTrue);
    });

    test('public domain', () {
      expect(rightsOk('Public domain', null, 'x'), isTrue);
      expect(rightsOk('public domain (cc0)', null, 'x'), isTrue);
    });

    test('CC BY and CC BY-SA', () {
      expect(rightsOk('CC BY 4.0', null, 'x'), isTrue);
      expect(rightsOk('CC-BY 2.5', null, 'x'), isTrue);
      expect(rightsOk('CC BY-SA', null, 'x'), isTrue);
      expect(rightsOk('cc by-sa 4.0', null, 'x'), isTrue);
      expect(rightsOk('Creative Commons Attribution 4.0', null, 'x'), isTrue);
      expect(rightsOk('Creative Commons Attribution-ShareAlike 4.0', null, 'x'),
          isTrue);
    });

    test('a licence URL on its own', () {
      expect(rightsOk('', 'https://creativecommons.org/publicdomain/zero/1.0/', 'x'),
          isTrue);
      expect(rightsOk('', 'https://creativecommons.org/publicdomain/mark/1.0/', 'x'),
          isTrue);
      expect(rightsOk('', 'https://creativecommons.org/licenses/by/4.0/', 'x'),
          isTrue);
      expect(rightsOk('', 'https://creativecommons.org/licenses/by-sa/4.0/', 'x'),
          isTrue);
    });
  });

  group('rightsOk refuses what may not', () {
    test('non-commercial and no-derivatives', () {
      expect(rightsOk('CC BY-NC 4.0', null, 'x'), isFalse);
      expect(rightsOk('CC BY-ND 4.0', null, 'x'), isFalse);
      expect(rightsOk('CC BY-NC-SA 4.0', null, 'x'), isFalse);
      expect(rightsOk('', 'https://creativecommons.org/licenses/by-nc/4.0/', 'x'),
          isFalse);
      expect(rightsOk('', 'https://creativecommons.org/licenses/by-nd/4.0/', 'x'),
          isFalse);
    });

    test('an unknown or missing licence', () {
      expect(rightsOk('', null, 'x'), isFalse);
      expect(rightsOk('   ', null, 'x'), isFalse);
      expect(rightsOk('Unknown', null, 'x'), isFalse);
      expect(rightsOk('All rights reserved', null, 'x'), isFalse);
      expect(rightsOk('License per page', null, 'x'), isFalse);
      expect(rightsOk('Verify', null, 'x'), isFalse);
      expect(rightsOk('review', null, 'x'), isFalse);
    });

    test('a page that only mentions creativecommons.org', () {
      expect(rightsOk('', 'https://creativecommons.org/', 'x'), isFalse);
      expect(rightsOk('', 'https://example.org/creativecommons.org/', 'x'),
          isFalse);
    });

    test('a licence that is hedged', () {
      expect(rightsOk('CC BY 4.0 or later', null, 'x'), isFalse);
      expect(rightsOk('CC BY / CC BY-SA', null, 'x'), isFalse);
    });

    test('wikisource, whatever the licence says', () {
      expect(rightsOk('CC0 1.0', null, 'en.wikisource.org'), isFalse);
      expect(rightsOk('Public domain', null, 'WikiSource'), isFalse);
    });
  });
}
