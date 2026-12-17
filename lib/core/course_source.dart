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

String courseSourceLine(String? note, String? channel, {String? label}) {
  final n = (note ?? '').trim();
  if (n.isNotEmpty) return n;
  final c = (channel ?? '').trim();
  if (c.isEmpty) return '';
  // The word before the colon comes from the caller's own language. Without
  // one the line shows the attribution alone, never an Arabic word on a
  // French or English screen.
  final prefix = (label ?? '').trim();
  // Only known sources that require attribution; any other channel shows nothing.
  final low = c.toLowerCase();
  for (final k in _known) {
    if (low.contains(k[0])) {
      final credit = '${k[1]} · ${k[2]}';
      return prefix.isEmpty ? credit : '$prefix: $credit';
    }
  }
  return '';
}

const _knownUrls = <List<String>>[
  ['mit', 'https://ocw.mit.edu/'],
  ['yale', 'https://oyc.yale.edu/'],
  ['khan', 'https://www.khanacademy.org/'],
];

/// Official source page for known licensed sources (empty otherwise).
String courseSourceUrl(String? note, String? channel) {
  final low = '${note ?? ''} ${channel ?? ''}'.toLowerCase();
  if (low.contains('mit opencourseware') || low.contains('mit ocw')) return _knownUrls[0][1];
  if (low.contains('open yale')) return _knownUrls[1][1];
  if (low.contains('khan academy')) return _knownUrls[2][1];
  return '';
}
