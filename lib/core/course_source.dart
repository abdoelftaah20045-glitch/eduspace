/// Source and license line shown under a course. Fully automatic: a saved
/// note (column source_note, filled at import or edited by the admin) wins;
/// otherwise a known open-course channel gives its name and license; any
/// other channel shows nothing.
const _known = <List<String>>[
  ['mit opencourseware', 'MIT OpenCourseWare', 'CC BY-NC-SA 4.0'],
  ['mit ocw', 'MIT OpenCourseWare', 'CC BY-NC-SA 4.0'],
  ['open yale', 'Open Yale Courses', 'CC BY-NC-SA 3.0'],
  ['khan academy', 'Khan Academy', 'CC BY-NC-SA'],
];

String courseSourceLine(String? note, String? channel) {
  final n = (note ?? '').trim();
  if (n.isNotEmpty) return n;
  final c = (channel ?? '').trim();
  if (c.isEmpty) return '';
  // Only known sources that require attribution; any other channel shows nothing.
  final low = c.toLowerCase();
  for (final k in _known) {
    if (low.contains(k[0])) {
      return 'المصدر: ${k[1]} · ${k[2]}';
    }
  }
  return '';
}
