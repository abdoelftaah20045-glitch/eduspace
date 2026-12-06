import 'dart:convert';
import 'dart:io';

/// Reads the CSV an export wrote, so the same file can be put back.
///
/// The file is one CSV holding every table: two `#` lines of prelude, then per
/// table a blank line, a manifest line `# <table> (<rows>)`, an unquoted header
/// row of column names, and one line per row with every field quoted and inner
/// quotes doubled. A table with no rows has the manifest line and nothing else.
///
/// Reading it back is not `split('\n')`: lesson bodies and course descriptions
/// contain real newlines, and one value in the real file is longer than 131,072
/// characters. So the parser is a character state machine, and the file is
/// streamed rather than held in memory.
class ExportSection {
  ExportSection({
    required this.table,
    required this.declared,
    required this.path,
  });

  final String table;

  /// What the manifest line says the table holds.
  final int declared;

  /// Where this table's rows were written as one JSON object per line.
  final String path;

  int parsed = 0;
  List<String> columns = const <String>[];

  bool get isComplete => parsed == declared;

  bool get isEmpty => declared == 0 && parsed == 0;
}

class ExportFile {
  ExportFile(this.sections);

  final List<ExportSection> sections;

  ExportSection? sectionFor(String table) {
    for (final s in sections) {
      if (s.table == table) return s;
    }
    return null;
  }

  int get totalRows {
    var n = 0;
    for (final s in sections) {
      n += s.parsed;
    }
    return n;
  }

  /// Splits [source] into one file per table under [outDir], parsing every row
  /// once. Nothing is held in memory beyond one stream chunk.
  static Future<ExportFile> split(File source, Directory outDir) async {
    await outDir.create(recursive: true);
    final sections = <ExportSection>[];
    final sinks = <IOSink>[];
    ExportSection? current;
    IOSink? sink;

    void closeCurrent() {
      final s = sink;
      sink = null;
      if (s != null) sinks.add(s);
    }

    final parser = CsvStreamParser(
      onTable: (table, declared) {
        closeCurrent();
        final sec = ExportSection(
          table: table,
          declared: declared,
          path: '${outDir.path}/$table.jsonl',
        );
        sink = File(sec.path).openWrite();
        sections.add(sec);
        current = sec;
      },
      onHeader: (columns) {
        current?.columns = columns;
      },
      onRow: (values) {
        final sec = current;
        final out = sink;
        if (sec == null || out == null) return;
        final map = <String, dynamic>{};
        for (var i = 0; i < values.length && i < sec.columns.length; i++) {
          final key = sec.columns[i];
          map[key] = _typed(key, values[i]);
        }
        out.writeln(jsonEncode(map));
        sec.parsed += 1;
      },
    );

    await for (final chunk in source
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))) {
      parser.feed(chunk);
    }
    parser.close();
    closeCurrent();
    // Every writer is closed before anything reads the files back, so a table
    // is never half on disk when the restore starts.
    for (final s in sinks) {
      await s.close();
    }
    return ExportFile(sections);
  }

  /// Columns the export writes as Dart's toString rather than JSON, so the
  /// restore has to turn them back into something Postgres can cast.
  static const _structured = <String>{
    'selected_option_ids',
    'questions',
    'data',
    'setting_value',
  };

  /// `""` means "was null" in the export, and a Dart list or map is turned back
  /// into a JSON array or object so the server can cast it to the column type.
  static dynamic _typed(String column, String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (!_structured.contains(column)) return raw;
    if (raw.startsWith('[') && raw.endsWith(']')) {
      final inner = raw.substring(1, raw.length - 1).trim();
      if (inner.isEmpty) return const <String>[];
      return [for (final part in inner.split(', ')) part];
    }
    if (raw.startsWith('{') && raw.endsWith('}')) {
      final inner = raw.substring(1, raw.length - 1).trim();
      final map = <String, dynamic>{};
      if (inner.isNotEmpty) {
        for (final part in inner.split(', ')) {
          final at = part.indexOf(': ');
          if (at <= 0) continue;
          map[part.substring(0, at)] = part.substring(at + 2);
        }
      }
      return map;
    }
    return raw;
  }
}

/// Parent tables before the tables that point at them, so a restore never
/// inserts a row whose parent is missing. Anything not listed here is not
/// restorable, and the screen says so instead of guessing.
const List<String> kRestoreOrder = <String>[
  'tenant_settings',
  'tenant_memberships',
  'user_roles',
  'question_banks',
  'courses',
  'course_sections',
  'lessons',
  'lesson_files',
  'lesson_translations',
  'exams',
  'questions',
  'exam_questions',
  'question_options',
  'exam_attempts',
  'answers',
  'favorites',
  'course_reviews',
  'course_threads',
  'course_replies',
  'enrollments',
  'lesson_progress',
  'assignments',
  'assignment_submissions',
  'question_marks',
  'announcements',
  'notifications',
  'library_folders',
  'library_items',
  'live_sessions',
  'live_attendance',
  'support_tickets',
  'support_messages',
  'coupons',
  'subscription_plans',
  'subscriptions',
  'payment_requests',
  'invitations',
  'certificates',
  'course_staff',
];

/// Character state machine for the export CSV. Emits the manifest, the header
/// and one callback per row, and never treats a newline inside a quoted value
/// as a record break.
class CsvStreamParser {
  CsvStreamParser({
    required this.onTable,
    required this.onHeader,
    required this.onRow,
  });

  final void Function(String table, int declared) onTable;
  final void Function(List<String> columns) onHeader;
  final void Function(List<String?> values) onRow;

  static final RegExp _manifest = RegExp(r'^#\s*([a-z_]+)\s*\((\d+)\)$');

  bool _inQuotes = false;
  bool _quotePending = false;
  bool _comment = false;
  bool _atLineStart = true;
  bool _headerDone = false;
  final StringBuffer _commentLine = StringBuffer();
  final StringBuffer _field = StringBuffer();
  List<String?> _fields = <String?>[];
  List<String> _columns = const <String>[];

  void feed(String chunk) {
    var start = 0;
    if (_quotePending) {
      _quotePending = false;
      if (chunk.isNotEmpty && chunk[0] == '"') {
        _field.write('"');
        start = 1;
      } else {
        _inQuotes = false;
      }
    }
    for (var i = start; i < chunk.length; i++) {
      final c = chunk[i];
      if (_comment) {
        if (c == '\n') {
          _finishComment();
        } else if (c != '\r') {
          _commentLine.write(c);
        }
        continue;
      }
      if (_inQuotes) {
        if (c == '"') {
          if (i + 1 < chunk.length) {
            if (chunk[i + 1] == '"') {
              _field.write('"');
              i++;
            } else {
              _inQuotes = false;
            }
          } else {
            // The pair may be split across chunks; decide on the next one.
            _quotePending = true;
          }
        } else {
          _field.write(c);
        }
        continue;
      }
      if (c == '"') {
        _inQuotes = true;
        _atLineStart = false;
        continue;
      }
      if (c == ',') {
        _fields.add(_field.toString());
        _field.clear();
        _atLineStart = false;
        continue;
      }
      if (c == '\n') {
        _endRecord();
        continue;
      }
      if (c == '\r') continue;
      if (_atLineStart && c == '#') {
        _comment = true;
        _commentLine.clear();
        _commentLine.write(c);
        continue;
      }
      _atLineStart = false;
      _field.write(c);
    }
  }

  /// Flushes a last record that had no trailing newline.
  void close() {
    if (_field.isNotEmpty || _fields.isNotEmpty) _endRecord();
  }

  void _finishComment() {
    _comment = false;
    _atLineStart = true;
    final line = _commentLine.toString().trim();
    _commentLine.clear();
    final m = _manifest.firstMatch(line);
    if (m == null) return;
    _columns = const <String>[];
    _headerDone = false;
    _fields = <String?>[];
    _field.clear();
    onTable(m.group(1)!, int.parse(m.group(2)!));
  }

  void _endRecord() {
    _atLineStart = true;
    if (_fields.isEmpty && _field.isEmpty) return;
    _fields.add(_field.toString());
    _field.clear();
    final row = _fields;
    _fields = <String?>[];
    if (!_headerDone) {
      _headerDone = true;
      _columns = [for (final v in row) v ?? ''];
      onHeader(_columns);
      return;
    }
    final out = <String?>[];
    for (var i = 0; i < _columns.length; i++) {
      final v = i < row.length ? row[i] : null;
      out.add(v == null || v.isEmpty ? null : v);
    }
    onRow(out);
  }
}
