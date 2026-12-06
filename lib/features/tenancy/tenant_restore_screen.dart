import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/l10n.dart';
import 'data/export_file.dart';
import 'data/tenancy_repo.dart';

/// Super admin: put an export file back.
///
/// The danger zone can delete an organization's data. This is the other half:
/// the CSV the export wrote can be chosen here, shown table by table before
/// anything is written, and then put back with the same ids.
///
/// The order is the promise: see what the file holds, confirm, then restore.
/// Nothing here deletes anything, so a half-finished restore leaves the
/// organization at least as full as it was.
class TenantRestoreScreen extends StatefulWidget {
  const TenantRestoreScreen({
    super.key,
    required this.tenantId,
    required this.tenantName,
  });

  final String tenantId;
  final String tenantName;

  @override
  State<TenantRestoreScreen> createState() => _TenantRestoreScreenState();
}

class _TenantRestoreScreenState extends State<TenantRestoreScreen> {
  bool _busy = false;
  String _stage = '';
  String? _pickedName;
  String? _error;
  ExportFile? _file;
  final Map<String, Map<String, dynamic>> _results =
      <String, Map<String, dynamic>>{};
  int _done = 0;
  int _total = 0;

  Future<void> _pick() async {
    final s = S.of(context);
    setState(() {
      _error = null;
      _file = null;
      _results.clear();
      _done = 0;
      _total = 0;
    });
    try {
      final picked = await FilePicker.pickFiles();
      if (picked.isEmpty) return;
      final f = picked.first;
      final path = f.path;
      if (path == null) return;
      if (!mounted) return;
      setState(() {
        _busy = true;
        _stage = s.t('dz_restore_reading');
        _pickedName = f.name;
      });
      final dir = await getTemporaryDirectory();
      final out = Directory('${dir.path}/deki_import_${widget.tenantId}');
      if (await out.exists()) await out.delete(recursive: true);
      final parsed = await ExportFile.split(File(path), out);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _file = parsed;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _run() async {
    final s = S.of(context);
    final file = _file;
    if (file == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('dz_restore_go')),
        content: Text(s.t('dz_restore_confirm')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('dz_restore_go'))),
        ],
      ),
    );
    if (ok != true) return;

    final tables = <String>[
      for (final t in kRestoreOrder)
        if ((file.sectionFor(t)?.parsed ?? 0) > 0) t,
    ];
    if (tables.isEmpty) {
      setState(() => _error = s.t('dz_restore_nothing'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _results.clear();
      _done = 0;
      _total = tables.length;
      _stage = s.t('dz_restore_running');
    });
    for (final table in tables) {
      final sec = file.sectionFor(table);
      if (sec == null) continue;
      if (!mounted) return;
      setState(() => _stage = '${s.t('dz_restore_running')} $table');
      try {
        _results[table] = await _importSection(table, sec);
      } catch (e) {
        if (TenancyRepository.isMissingSchema(e)) {
          // The server function is not there yet. Say that, instead of
          // reporting every table as a skipped failure.
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = s.t('dz_not_set_up');
          });
          return;
        }
        _results[table] = <String, dynamic>{
          'restored': 0,
          'skipped': sec.parsed,
          'reasons': <String>['$e'],
        };
      }
      if (!mounted) return;
      setState(() => _done += 1);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _stage = s.t('dz_restore_done');
    });
  }

  /// One table, a few hundred rows per call. The batch is bounded by bytes as
  /// well as rows (300 rows or 600 KB, whichever comes first): a lesson body can
  /// be very long, and a chunk of long bodies would hit the request limit the
  /// export hit. If a chunk is still too big, it is halved and sent again rather
  /// than lost.
  Future<Map<String, dynamic>> _importSection(
      String table, ExportSection sec) async {
    var restored = 0;
    var skipped = 0;
    final reasons = <String>[];
    var batch = <Map<String, dynamic>>[];
    var bytes = 0;

    Future<void> send(List<Map<String, dynamic>> rows) async {
      if (rows.isEmpty) return;
      try {
        final res = await TenancyRepository.restoreTable(
            widget.tenantId, table, rows);
        restored += (res['restored'] as num?)?.toInt() ?? 0;
        skipped += (res['skipped'] as num?)?.toInt() ?? 0;
        final errs = res['errors'];
        if (errs is List) {
          for (final e in errs) {
            if (e is Map && reasons.length < 5) {
              reasons.add('${e['row']}: ${e['error']}');
            }
          }
        }
      } catch (e) {
        // A request that is too big for the gateway fails whole, not row by
        // row. Halving it and sending the halves turns that into a few more
        // calls instead of a table that cannot be restored at all. The server
        // call is one transaction and the import is idempotent, so a half that
        // was already written is only written again.
        if (TenancyRepository.isMissingSchema(e)) rethrow;
        if (rows.length <= 1) {
          skipped += 1;
          if (reasons.length < 5) reasons.add('$e');
          return;
        }
        final mid = rows.length ~/ 2;
        await send(rows.sublist(0, mid));
        await send(rows.sublist(mid));
      }
    }

    Future<void> flush() async {
      if (batch.isEmpty) return;
      final sent = batch;
      batch = <Map<String, dynamic>>[];
      bytes = 0;
      await send(sent);
    }

    final lines = File(sec.path)
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.isEmpty) continue;
      final obj = jsonDecode(line);
      if (obj is! Map) continue;
      batch.add(Map<String, dynamic>.from(obj));
      bytes += line.length + 1;
      if (batch.length >= 300 || bytes >= 600000) await flush();
      if (!mounted) break;
    }
    await flush();
    return <String, dynamic>{
      'restored': restored,
      'skipped': skipped,
      'reasons': reasons,
    };
  }

  int get _restoredTotal {
    var n = 0;
    for (final r in _results.values) {
      n += (r['restored'] as num?)?.toInt() ?? 0;
    }
    return n;
  }

  int get _skippedTotal {
    var n = 0;
    for (final r in _results.values) {
      n += (r['skipped'] as num?)?.toInt() ?? 0;
    }
    return n;
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final file = _file;
    final byTable = <String, ExportSection>{
      for (final sec in file?.sections ?? const <ExportSection>[])
        sec.table: sec,
    };
    final inFile = <String>{
      for (final t in kRestoreOrder)
        if ((byTable[t]?.parsed ?? 0) > 0) t,
    };
    // A table the export wrote with no rows is not a loss: there was nothing in
    // it. A table the file does not mention at all is the real gap, and the two
    // are shown apart so an empty table never reads as missing data.
    final emptyInFile = <String>[
      for (final t in kRestoreOrder)
        if (byTable.containsKey(t) && (byTable[t]?.parsed ?? 0) == 0) t,
    ];
    final missing = <String>[
      for (final t in kRestoreOrder)
        if (!byTable.containsKey(t)) t,
    ];
    final unknown = <String>[
      for (final sec in file?.sections ?? const <ExportSection>[])
        if (sec.parsed > 0 && !kRestoreOrder.contains(sec.table)) sec.table,
    ];

    return Scaffold(
      appBar: AppBar(title: Text(s.t('dz_restore'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(widget.tenantName,
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(s.t('dz_restore_body')),
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.folder_open),
            label: Text(s.t('dz_restore_pick')),
          ),
          if (_pickedName != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_pickedName!,
                  style: Theme.of(context).textTheme.bodySmall),
            ),
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Text(_total > 0 ? '$_done / $_total  $_stage' : _stage),
                ],
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_error!,
                  style: TextStyle(color: Colors.red.shade700)),
            ),
          if (file != null) ...[
            const Divider(height: 32),
            Text(s.t('dz_restore_preview'),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final sec in file.sections)
              if (sec.parsed > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Expanded(child: Text(sec.table)),
                      Text('${sec.parsed}'),
                      if (_results.containsKey(sec.table))
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            '${(_results[sec.table]!['restored'] as num?)?.toInt() ?? 0}'
                            ' / -${(_results[sec.table]!['skipped'] as num?)?.toInt() ?? 0}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
            if (emptyInFile.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(s.t('dz_restore_empty'),
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(emptyInFile.join(', '),
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            if (missing.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(s.t('dz_restore_warn'),
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(missing.join(', '),
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            if (unknown.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(s.t('dz_restore_unknown'),
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(unknown.join(', '),
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _busy || inFile.isEmpty ? null : _run,
              icon: const Icon(Icons.upload_file),
              label: Text(s.t('dz_restore_go')),
            ),
            if (_results.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '${s.t('dz_restore_restored')}: $_restoredTotal  ·  '
                '${s.t('dz_restore_skipped')}: $_skippedTotal',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final entry in _results.entries)
                if (((entry.value['skipped'] as num?)?.toInt() ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '${entry.key}: ${(entry.value['reasons'] as List? ?? const []).join(' | ')}',
                      style: TextStyle(color: Colors.orange.shade900),
                    ),
                  ),
            ],
          ],
        ],
      ),
    );
  }
}
