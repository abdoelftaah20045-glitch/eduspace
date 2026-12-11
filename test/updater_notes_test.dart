import 'package:eduspace_app/core/updater.dart';
import 'package:flutter_test/flutter_test.dart';

/// ci/release_notes.txt can carry one line per language, tagged "[ar] ...",
/// "[en] ...". The dialog and the update card show the line for the language
/// the person reads, so these tests pin the picking and the fallbacks.
void main() {
  const tagged = '[ar] مرحبا\n[en] Hello\n[fr] Bonjour\n[de] Hallo\n[es] Hola';

  test('picks the line for the reader language', () {
    expect(localizedNotes(tagged, 'ar'), 'مرحبا');
    expect(localizedNotes(tagged, 'en'), 'Hello');
    expect(localizedNotes(tagged, 'fr'), 'Bonjour');
    expect(localizedNotes(tagged, 'de'), 'Hallo');
    expect(localizedNotes(tagged, 'es'), 'Hola');
  });

  test('falls back to English when the reader language has no line', () {
    const notes = '[ar] مرحبا\n[en] Hello';
    expect(localizedNotes(notes, 'de'), 'Hello');
  });

  test('falls back to any line when there is no English line either', () {
    expect(localizedNotes('[ar] مرحبا', 'de'), 'مرحبا');
  });

  test('notes without tags are shown unchanged', () {
    const plain = 'What is new: fixes and improvements';
    expect(localizedNotes(plain, 'de'), plain);
  });

  test('a tag that is not at the start of a line is not a language line', () {
    const plain = 'Note: [en] is a tag';
    expect(localizedNotes(plain, 'en'), plain);
  });

  test('surrounding spaces and an unknown tag are handled', () {
    expect(localizedNotes('  [en]   Hello there  ', 'en'), 'Hello there');
    expect(localizedNotes('[xx] ignored\n[en] kept', 'en'), 'kept');
  });
}
