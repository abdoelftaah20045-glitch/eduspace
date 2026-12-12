import 'package:eduspace_app/features/library/book_links.dart';
import 'package:flutter_test/flutter_test.dart';

/// The credit line under a book cover is for the licences that ask for it.
void main() {
  test('a book that names its source always gets a line', () {
    expect(BookCredit.needs('Archive.org', ''), isTrue);
    expect(BookCredit.needs('Archive.org', 'CC0'), isTrue);
  });

  test('licences that ask for attribution get a line', () {
    expect(BookCredit.needs('', 'CC BY 4.0'), isTrue);
    expect(BookCredit.needs('', 'CC BY-SA 3.0'), isTrue);
    expect(BookCredit.needs('', 'All rights reserved'), isTrue);
  });

  test('public domain and CC0 do not', () {
    expect(BookCredit.needs('', 'CC0'), isFalse);
    expect(BookCredit.needs('', 'CC0 1.0 Universal'), isFalse);
    expect(BookCredit.needs('', 'Public Domain'), isFalse);
    expect(BookCredit.needs('', 'public-domain'), isFalse);
    expect(BookCredit.needs('', 'PD'), isFalse);
  });

  test('a book with neither source nor licence stays clean', () {
    expect(BookCredit.needs('', ''), isFalse);
    expect(BookCredit.needs('   ', '  '), isFalse);
  });
}
