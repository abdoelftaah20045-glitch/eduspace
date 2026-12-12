import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/disk_cache.dart';
import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import '../../core/scoped_cache.dart';
import 'data/tenancy_repo.dart';
import 'tenant_restore_screen.dart';

/// Super admin: delete an organization's data, in guarded steps and three
/// levels of blast radius.
///
/// The order here is the promise: see the counts, export them to a file, type a
/// word by hand, then delete. The server repeats the super-admin check (part81),
/// so this screen cannot be used by anyone else even if they call the API.
class TenantDangerZoneScreen extends StatefulWidget {
  const TenantDangerZoneScreen({
    super.key,
    required this.tenantId,
    required this.tenantName,
    required this.tenantSlug,
  });

  final String tenantId;
  final String tenantName;
  final String tenantSlug;

  @override
  State<TenantDangerZoneScreen> createState() => _TenantDangerZoneScreenState();
}

class _TenantDangerZoneScreenState extends State<TenantDangerZoneScreen> {
  /// scope -> (label key, tables it counts and deletes)
  static const _contentScopes = <String, (String, List<String>)>{
    'courses': ('dz_courses', ['courses']),
    'exams': ('dz_exams', ['exams', 'question_banks', 'questions']),
    'library': ('dz_library', ['library_items', 'library_folders']),
    'announcements': ('dz_announcements', ['announcements']),
    'enrollments': ('dz_enrollments', ['enrollments']),
    'certificates': ('dz_certificates', ['certificates']),
    'members': ('dz_members', ['members']),
  };

  /// Tables exported for a factory reset.
  static const _factoryTables = <String>[
    'courses',
    'exams',
    'question_banks',
    'questions',
    'library_items',
    'library_folders',
    'announcements',
    'enrollments',
    'certificates',
    'assignments',
    'notifications',
    'live_sessions',
    'support_tickets',
  ];

  Map<String, dynamic>? _counts;
  bool _loading = true;
  bool _notSetUp = false;
  bool _failed = false;
  final Set<String> _selected = {};
  bool _exported = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _restoreExportStamp();
  }

  /// Remembers that this organization was exported, so the unlock survives the
  /// screen being rebuilt. Android can recreate the activity while the share
  /// sheet is open, and an in-memory flag alone then comes back as "not
  /// exported" even though the file is on the phone.
  String get _stampKey => 'dz_export_${widget.tenantId}';

  Future<void> _restoreExportStamp() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_stampKey);
      if (raw == null) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final scopes = [for (final v in (m['scopes'] as List? ?? const [])) '$v'];
      final at = DateTime.tryParse('${m['at'] ?? ''}');
      if (scopes.isEmpty || at == null) return;
      if (DateTime.now().difference(at).inHours >= 12) return;
      if (!mounted) return;
      setState(() {
        _selected
          ..clear()
          ..addAll(scopes);
        _exported = true;
      });
    } catch (_) {
      // An unreadable stamp just means the export has to run again.
    }
  }

  Future<void> _saveExportStamp() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
          _stampKey,
          jsonEncode({
            'scopes': _selected.toList(),
            'at': DateTime.now().toIso8601String(),
          }));
    } catch (_) {
      // Not fatal: the screen still unlocks for this visit.
    }
  }

  Future<void> _clearExportStamp() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_stampKey);
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final counts = await TenancyRepository.wipeCounts(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _counts = counts;
        _notSetUp = counts == null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  int _sum(List<String> keys) {
    var total = 0;
    for (final k in keys) {
      final v = _counts?[k];
      if (v is num) total += v.toInt();
    }
    return total;
  }

  int _countOf(String scope) {
    if (scope == 'reset') {
      // The server counts the people the reset would remove (part93). The old
      // sum is only for a database that does not have that count yet.
      final staff = _counts?['staff_members'];
      if (staff is num) return staff.toInt();
      return _sum(['members', 'tenant_roles', 'course_staff', 'invitations']);
    }
    if (scope == 'factory') {
      return _sum([
        ..._factoryTables,
        'members',
        'tenant_roles',
        'course_staff',
        'invitations',
      ]);
    }
    return _sum(_contentScopes[scope]!.$2);
  }

  bool get _isFactory => _selected.contains('factory');
  bool get _isReset => _selected.contains('reset');

  void _toggle(String scope) {
    setState(() {
      if (_isFactory) {
        // Factory reset is the whole thing; picking it clears the rest.
        _selected.clear();
        if (scope == 'factory') {
          _selected.add('factory');
        }
      } else if (!_selected.remove(scope)) {
        _selected.add(scope);
      }
      _exported = false;
    });
    _clearExportStamp();
  }

  String get _confirmWord {
    if (_isFactory) return 'FACTORY';
    if (_isReset) return 'RESET';
    final slug = widget.tenantSlug.trim();
    return slug.isEmpty ? 'DELETE' : slug;
  }

  /// Tables the export could not read in full, so the delete stays locked.
  List<String> _exportShortfall = const [];

  /// Rows written per table by the last export, sent to the server so it can
  /// check the file against its own counts before it deletes anything.
  Map<String, int> _exportedCounts = const {};

  /// The scope whose export call failed, so the message can name it.
  String? _failedScope;

  /// Which count in the server's numbers belongs to one exported table.
  static const _countKeyForTable = <String, String>{
    'tenant_memberships': 'members',
  };

  /// Writes the export file and checks it against the server's counts.
  ///
  /// The rows come from one server function (part84) that runs as its owner and
  /// is super-admin only, so read policies cannot quietly drop rows, and the
  /// children the database deletes by cascade (answers, options, sections,
  /// lessons, submissions, ticket replies, attendance) are in the file too.
  Future<String> _buildCsv() async {
    // One server call per scope. A single call over everything can hit the
    // server's statement timeout, and then nothing is exported at all, so the
    // delete stays locked with no way forward. Per scope keeps each call
    // small and lets a failure name the part that failed.
    _failedScope = null;
    List<String>? tables;
    try {
      tables = await TenancyRepository.exportTables(
          widget.tenantId, _selected.toList());
    } catch (e) {
      // A database without part90 answers with a missing function; fall back
      // to one call per scope so the screen still works there.
      if (!TenancyRepository.isMissingSchema(e)) {
        _failedScope = _selected.isEmpty ? null : _selected.first;
        rethrow;
      }
      tables = null;
    }
    // Each table is written to its own part file the moment it has been
    // fetched, and its rows are released. The parts are joined in the server's
    // table order at the end, so the file is byte for byte what the old
    // one-string writer produced, but the rows of every table are never in
    // memory together and the whole CSV is never one string.
    final dir = await getTemporaryDirectory();
    final order = <String>[];
    final partFiles = <String, File>{};
    final exported = <String, int>{};

    Future<void> writePart(String name, dynamic raw) async {
      final part = File('${dir.path}/deki_export_part_${order.length}.tmp');
      final rows = raw is List
          ? [
              for (final r in raw)
                if (r is Map) Map<String, dynamic>.from(r)
            ]
          : <Map<String, dynamic>>[];
      final sink = part.openWrite();
      try {
        sink.writeln('');
        sink.writeln('# $name (${rows.length})');
        if (rows.isNotEmpty) {
          final cols = rows.first.keys.toList();
          sink.writeln(cols.join(','));
          for (final r in rows) {
            sink.writeln(cols
                .map((k) => '"${'${r[k] ?? ''}'.replaceAll('"', '""')}"')
                .join(','));
          }
        }
      } finally {
        await sink.close();
      }
      order.add(name);
      partFiles[name] = part;
      exported[name] = rows.length;
    }

    try {
      if (tables != null) {
        // Tables do not depend on each other, so they are fetched four at a
        // time, each still walking its own pages in order.
        const parallel = 4;
        final queue = List<String>.from(tables);
        Object? failure;
        String? failedTable;
        Future<void> worker() async {
          while (queue.isNotEmpty && failure == null) {
            final table = queue.removeAt(0);
            try {
              final rows = await _exportTableRows(table);
              await _writePartLocked(table, rows, writePart);
            } catch (e) {
              if (failure == null) {
                failure = e;
                failedTable = table;
              }
              return;
            }
          }
        }

        await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
        final Object? failed = failure;
        if (failed != null) {
          _failedScope = failedTable;
          throw failed;
        }
      } else {
        final data = <String, dynamic>{};
        for (final scope in _selected.toList()) {
          try {
            final one =
                await TenancyRepository.exportData(widget.tenantId, [scope]);
            for (final e in one.entries) {
              // First scope wins: two scopes can cover the same table (members
              // and reset both include memberships), so appending would double.
              data.putIfAbsent(e.key, () => e.value);
            }
          } catch (e) {
            _failedScope = scope;
            rethrow;
          }
        }
        for (final name in data.keys.toList()) {
          await writePart(name, data[name]);
          data[name] = null;
        }
      }

      // Join in the server's table order (or the scope order on the fallback),
      // so the same data always produces the same file.
      final sequence = tables ?? List<String>.from(order);
      final file = File('${dir.path}/deki_export_${widget.tenantId}.csv');
      final out = file.openWrite();
      try {
        out.writeln('# Deki export - ${widget.tenantName} (${widget.tenantId})');
        out.writeln('# ${DateTime.now().toUtc().toIso8601String()}');
        for (final name in sequence) {
          final part = partFiles[name];
          if (part == null) continue;
          await out.addStream(part.openRead());
        }
      } finally {
        await out.close();
      }
      final shortfall = <String>[];
      for (final entry in exported.entries) {
        final key = _countKeyForTable[entry.key] ?? entry.key;
        final expected = _counts?[key];
        if (expected is num && entry.value < expected.toInt()) {
          shortfall.add(entry.key);
        }
      }
      _exportShortfall = shortfall;
      _exportedCounts = Map<String, int>.from(exported);
      return file.path;
    } finally {
      for (final part in partFiles.values) {
        try {
          await part.delete();
        } catch (_) {}
      }
    }
  }

  /// Part files are numbered from the shared order list, so two workers must
  /// not write at once. The fetch is the slow part and stays parallel.
  Future<void> _partChain = Future<void>.value();
  Future<void> _writePartLocked(String name, dynamic rows,
      Future<void> Function(String, dynamic) write) {
    final next = _partChain.then((_) => write(name, rows));
    _partChain = next.catchError((_) {});
    return next;
  }

  /// Every row of one table, page by page when the database has part91b, so a
  /// single request is never big enough to hit a statement or gateway limit.
  /// Falls back to one whole-table call on a database without the paged helper.
  Future<List<dynamic>> _exportTableRows(String table) async {
    // 1000 rows a page: a page stays a few megabytes at most, and the number
    // of round trips drops about four fold against 400.
    const pageSize = 1000;
    final rows = <dynamic>[];
    var offset = 0;
    var more = true;
    while (more) {
      List<dynamic> part;
      try {
        part = await TenancyRepository.exportTablePage(
            widget.tenantId, table, offset, pageSize);
      } catch (e) {
        if (offset == 0 && TenancyRepository.isMissingSchema(e)) {
          return TenancyRepository.exportTable(widget.tenantId, table);
        }
        rethrow;
      }
      rows.addAll(part);
      offset += part.length;
      more = part.length >= pageSize;
    }
    return rows;
  }

  /// Fresh server counts, taken as the export starts. The comparison has to be
  /// against this moment: rows keep being created while the export runs, and an
  /// older count would make a complete export look short.
  Future<void> _refreshCounts() async {
    try {
      final counts = await TenancyRepository.wipeCounts(widget.tenantId);
      if (counts != null && mounted) setState(() => _counts = counts);
    } catch (_) {
      // A count that cannot be refreshed is not a reason to stop the export.
    }
  }

  Future<void> _export() async {
    final s = S.of(context);
    if (_selected.isEmpty) {
      _snack(s.t('dz_nothing_selected'));
      return;
    }
    setState(() => _busy = true);
    try {
      await _refreshCounts();
      final path = await _buildCsv();
      if (!mounted) return;
      final shortfall = _exportShortfall;
      // The file is on the phone, but the server deletes nothing for this
      // organization without a record of the export (part93). So the delete
      // only unlocks once the record lands. The file is still shared either
      // way: a written copy is worth having even when it could not be
      // registered.
      Object? recordError;
      try {
        await TenancyRepository.recordExport(
            widget.tenantId, _selected.toList(), _exportedCounts);
      } catch (e) {
        recordError = e;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _exported = recordError == null;
      });
      if (recordError == null) await _saveExportStamp();
      final Object? failedRecord = recordError;
      if (failedRecord != null) {
        _snack(TenancyRepository.isMissingSchema(failedRecord)
            ? s.t('dz_record_sql')
            : '${s.t('dz_record_failed')} (${_short(failedRecord)})');
      } else {
        _snack(shortfall.isEmpty
            ? s.t('dz_exported')
            : '${s.t('dz_export_incomplete')} ${shortfall.join(', ')}');
      }
      try {
        await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
      } catch (_) {
        // Written and saved; a failed share does not undo the export.
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final scope = _failedScope;
      _snack(TenancyRepository.isMissingSchema(e)
          ? s.t('dz_export_sql')
          : scope == null
              ? '${s.t('dz_export_failed')} (${_short(e)})'
              : '${s.t('dz_export_failed')} '
                  '(${s.t(_tableLabel(scope))}) ${_short(e)}');
    }
  }

  Future<void> _confirmDelete() async {
    final s = S.of(context);
    if (_selected.isEmpty) {
      _snack(s.t('dz_nothing_selected'));
      return;
    }
    if (!_exported) {
      _snack(s.t('dz_export_first'));
      return;
    }
    final lines = [
      for (final scope in _selected)
        if (scope == 'reset')
          '• ${s.t('dz_reset')}: ${_countOf(scope)}'
        else if (scope == 'factory')
          '• ${s.t('dz_factory')}'
        else
          '• ${s.t(_contentScopes[scope]!.$1)}: ${_countOf(scope)}',
    ].join('\n');
    final typed = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('dz_confirm_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.tenantName,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(lines),
              const SizedBox(height: 12),
              Text(_isFactory ? s.t('dz_factory_warning') : s.t('dz_reset_warning')),
              const SizedBox(height: 12),
              Text(s.t('dz_confirm_hint')),
              const SizedBox(height: 8),
              Text(
                _confirmWord,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              TextField(
                controller: typed,
                autofocus: true,
                decoration: InputDecoration(labelText: s.t('dz_confirm_label')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () {
              if (typed.text.trim() == _confirmWord) {
                Navigator.pop(ctx, true);
              } else {
                _snack(s.t('dz_confirm_mismatch'));
              }
            },
            child: Text(s.t('dz_delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      // The typed word goes with the call: the server checks it itself, and
      // also checks that an export for these scopes is on record.
      final result = await TenancyRepository.wipe(
          widget.tenantId, _selected.toList(), _confirmWord);
      // The wipe changed what every list would show, so drop the device and
      // in-memory copies. Without this the admin panel keeps showing rows that
      // no longer exist, which reads as a half-finished delete.
      try {
        ScopedCache.clearAll();
        await DiskCache.clear();
        await RemoteUi.load();
      } catch (_) {
        // The delete already happened; a cache that will not clear is not a
        // failed delete and must not be reported as one.
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _exported = false;
        _selected.clear();
      });
      await _clearExportStamp();
      await _load();
      if (!mounted) return;
      final done = result ?? const <String, dynamic>{};
      final parts = [
        for (final e in done.entries)
          if (e.value is num && (e.value as num) > 0 && e.key != 'reset' && e.key != 'factory')
            '${s.t(_tableLabel(e.key))}: ${e.value}',
      ];
      _snack(parts.isEmpty
          ? s.t('dz_done_none')
          : '${s.t('dz_done')} ${parts.join(' · ')}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack(_wipeError(s, e));
    }
  }

  /// A refused wipe has to say which gate refused it, not just "failed".
  String _wipeError(S s, Object e) {
    final text = e.toString();
    if (TenancyRepository.isMissingSchema(e)) return s.t('dz_wipe_sql');
    if (text.contains('DEKI_WIPE:confirmation_mismatch')) {
      return s.t('dz_err_confirm');
    }
    const marker = 'DEKI_WIPE:no_backup:';
    final at = text.indexOf(marker);
    if (at >= 0) {
      var reason = text.substring(at + marker.length);
      for (final stop in ['"', ', code', ', details', ')']) {
        final cut = reason.indexOf(stop);
        if (cut >= 0) reason = reason.substring(0, cut);
      }
      reason = reason.trim();
      return reason.isEmpty
          ? s.t('dz_err_no_backup')
          : '${s.t('dz_err_no_backup')} ($reason)';
    }
    return '${s.t('dz_wipe_failed')} (${_short(e)})';
  }

  /// The other half of the danger zone: put an export file back.
  void _openRestore() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => TenantRestoreScreen(
        tenantId: widget.tenantId,
        tenantName: widget.tenantName,
      ),
    ));
  }

  String _tableLabel(String table) {
    switch (table) {
      case 'courses':
        return 'dz_courses';
      case 'exams':
        return 'dz_exams';
      case 'questions':
        return 'dz_questions';
      case 'question_banks':
        return 'dz_question_banks';
      case 'exam_attempts':
        return 'dz_attempts';
      case 'library_items':
        return 'dz_library';
      case 'library_folders':
        return 'dz_folders';
      case 'announcements':
        return 'dz_announcements';
      case 'enrollments':
        return 'dz_enrollments';
      case 'certificates':
        return 'dz_certificates';
      case 'members':
        return 'dz_members';
      case 'reset':
        return 'dz_reset';
      case 'factory':
        return 'dz_factory';
      case 'everything':
        return 'dz_everything';
    }
    return table;
  }

  String _short(Object e) {
    final text = e.toString();
    return text.length > 120 ? text.substring(0, 120) : text;
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _scopeTile(String scope, String labelKey, {String? note}) {
    return CheckboxListTile(
      value: _selected.contains(scope),
      onChanged: (_) => _toggle(scope),
      title: Text(S.of(context).t(labelKey)),
      subtitle: note == null ? Text('${_countOf(scope)}') : Text('${_countOf(scope)} · $note'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('dz_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(s.t('generic_error'), textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                            onPressed: _load, child: Text(s.t('retry'))),
                      ],
                    ),
                  ),
                )
              : _notSetUp
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(s.t('dz_not_set_up'),
                        textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(widget.tenantName,
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(s.t('dz_body')),
                    const SizedBox(height: 16),
                    Text(s.t('dz_level_content'),
                        style: Theme.of(context).textTheme.titleMedium),
                    CheckboxListTile(
                      value: !_isFactory && !_isReset &&
                          _selected.length == _contentScopes.length,
                      onChanged: _isFactory || _isReset
                          ? null
                          : (v) {
                              setState(() {
                                _selected.clear();
                                if (v == true) {
                                  _selected.addAll(_contentScopes.keys);
                                }
                                _exported = false;
                              });
                              _clearExportStamp();
                            },
                      title: Text(s.t('dz_everything')),
                    ),
                    for (final scope in _contentScopes.keys)
                      IgnorePointer(
                        ignoring: _isFactory || _isReset,
                        child: Opacity(
                          opacity: _isFactory || _isReset ? 0.4 : 1,
                          child: _scopeTile(scope, _contentScopes[scope]!.$1),
                        ),
                      ),
                    if (_selected.contains('courses'))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          s.t('dz_courses_warning'),
                          style: TextStyle(color: Colors.orange.shade800),
                        ),
                      ),
                    if (_selected.contains('members'))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(s.t('dz_members_note')),
                      ),
                    const Divider(height: 32),
                    Text(s.t('dz_level_reset'),
                        style: Theme.of(context).textTheme.titleMedium),
                    _scopeTile('reset', 'dz_reset', note: s.t('dz_reset_note')),
                    const Divider(height: 32),
                    Text(s.t('dz_level_factory'),
                        style: Theme.of(context).textTheme.titleMedium),
                    _scopeTile('factory', 'dz_factory',
                        note: s.t('dz_factory_note')),
                    const SizedBox(height: 24),
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _export,
                      icon: const Icon(Icons.download),
                      label: Text(s.t('dz_export')),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _openRestore,
                      icon: const Icon(Icons.upload_file),
                      label: Text(s.t('dz_restore')),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _exported ? s.t('dz_exported') : s.t('dz_export_first'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: Colors.red.shade700),
                      onPressed: _busy || !_exported ? null : _confirmDelete,
                      icon: const Icon(Icons.delete_forever),
                      label: Text(s.t('dz_delete')),
                    ),
                    const SizedBox(height: 8),
                    Text(s.t('dz_platform_note'),
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
    );
  }
}
