import 'package:eduspace_app/core/course_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// The attribution line under a course is read by students in five languages.
/// The word before the colon must come from the caller's language: an app in
/// French or German showing "المصدر" is a leak the reader cannot fix.
void main() {
  final arabic = RegExp(r'[\u0600-\u06FF]');

  test('without a label the line carries the attribution alone', () {
    final line = courseSourceLine(null, 'MIT OpenCourseWare');
    expect(line, 'MIT OpenCourseWare · CC BY-NC-SA 4.0');
    expect(arabic.hasMatch(line), isFalse);
  });

  test('a label in the caller\'s language is used as the prefix', () {
    expect(courseSourceLine(null, 'Open Yale', label: 'Source'),
        'Source: Open Yale Courses · CC BY-NC-SA 3.0');
    expect(courseSourceLine(null, 'khan academy', label: 'Quelle'),
        'Quelle: Khan Academy · CC BY-NC-SA');
  });

  test('an empty or blank label counts as none', () {
    expect(courseSourceLine(null, 'MIT OCW', label: ''),
        'MIT OpenCourseWare · CC BY-NC-SA 4.0');
    expect(courseSourceLine(null, 'MIT OCW', label: '   '),
        'MIT OpenCourseWare · CC BY-NC-SA 4.0');
  });

  test('a saved note wins over everything', () {
    expect(courseSourceLine('From the MIT archive', 'MIT OCW', label: 'Source'),
        'From the MIT archive');
  });

  test('an unknown channel or an empty one shows nothing', () {
    expect(courseSourceLine(null, 'Some Random Channel'), '');
    expect(courseSourceLine(null, ''), '');
    expect(courseSourceLine(null, null), '');
    expect(courseSourceLine('   ', '  '), '');
  });
}
