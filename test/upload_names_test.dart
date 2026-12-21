import 'package:flutter_test/flutter_test.dart';
import 'package:eduspace_app/core/upload_names.dart';

/// A student re-uploading the same file name gets the next free name instead of
/// an error, so the naming has to survive the shapes a real file picker hands
/// over: several dots, no extension, an Arabic name, a name that already carries
/// a counter, and a name with a leading dot and no extension.
void main() {
  test('a plain name gets -2 before its extension', () {
    expect(nextUploadName('essay.pdf'), 'essay-2.pdf');
  });

  test('only the last extension counts', () {
    expect(nextUploadName('my.file.name.pdf'), 'my.file.name-2.pdf');
  });

  test('a name with no extension still gets a suffix', () {
    expect(nextUploadName('notes'), 'notes-2');
  });

  test('a name already carrying a counter goes up by one', () {
    expect(nextUploadName('essay-2.pdf'), 'essay-3.pdf');
    expect(nextUploadName('essay-9.pdf'), 'essay-10.pdf');
  });

  test('a number that is part of the name is not a counter', () {
    expect(nextUploadName('chapter2.pdf'), 'chapter2-2.pdf');
    expect(nextUploadName('v1.2.pdf'), 'v1.2-2.pdf');
  });

  test('an Arabic file name keeps its extension', () {
    expect(nextUploadName('واجب.pdf'), 'واجب-2.pdf');
  });

  test('a leading dot with no extension is part of the name', () {
    expect(nextUploadName('.hidden'), '.hidden-2');
  });

  test('a trailing dot does not swallow the name', () {
    expect(nextUploadName('report.'), 'report.-2');
  });
}
