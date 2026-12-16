import 'package:eduspace_app/features/library/book_files.dart';
import 'package:flutter_test/flutter_test.dart';

/// The book cache renames a download into place once it is whole. A body that
/// stopped early still starts with the PDF magic bytes, so the only way to see
/// it is to compare what arrived with the length the server declared.
void main() {
  test('a short body is incomplete', () {
    expect(BookFiles.bodyIncomplete(900, 1000), isTrue);
  });

  test('a whole body is complete', () {
    expect(BookFiles.bodyIncomplete(1000, 1000), isFalse);
  });

  test('a server that sends no length is not judged', () {
    expect(BookFiles.bodyIncomplete(0, 0), isFalse);
    expect(BookFiles.bodyIncomplete(1234, 0), isFalse);
  });
}
