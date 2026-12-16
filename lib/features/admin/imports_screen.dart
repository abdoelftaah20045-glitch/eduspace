import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/tenant.dart';
import '../tenancy/data/tenancy_repo.dart';
import 'import_job.dart';
import 'server_import.dart';

/// One place to see every running import with live progress and a Stop button.
class ImportsScreen extends StatefulWidget {
  const ImportsScreen({super.key});

  @override
  State<ImportsScreen> createState() => _ImportsScreenState();
}

class _ImportsScreenState extends State<ImportsScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  Map<String, dynamic>? _books;
  bool _booksMissing = false;
  bool _booksDown = false;
  List<Map<String, dynamic>> _jobs = const [];
  List<Map<String, dynamic>> _plJobs = const [];
  Timer? _t;

  @override
  void initState() {
    super.initState();
    ImportJob.instance.restore();
    _poll();
    _t = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  /// Stop / continue on a job: when the server refuses or the row is not
  /// ours, say so instead of leaving the button looking dead.
  void _say() {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(S.of(context).t('generic_error'))));
  }

  Future<void> _poll() async {
    try {
      final j = await ServerImport.list();
      if (mounted) setState(() => _jobs = j);
      if (j.any((x) => x['status'] == 'running' || x['status'] == 'queued')) {
        ServerImport.kick();
      }
    } catch (_) {}
    try {
      final pj = await ServerPlaylist.list();
      if (mounted) setState(() => _plJobs = pj);
    } catch (_) {}
    try {
      final r = await _c.rpc('book_import_progress', params: {'t': TenantContext.id});
      if (!mounted) return;
      setState(() {
        _books = r is Map ? Map<String, dynamic>.from(r) : null;
        _booksMissing = r is! Map;
        _booksDown = false;
      });
    } catch (e) {
      if (!mounted) return;
      final missing = TenancyRepository.isMissingSchema(e);
      setState(() {
        _booksMissing = missing;
        _booksDown = !missing;
      });
    }
  }

  Future<void> _bookAction(String fn) async {
    var failed = false;
    try {
      await _c.rpc(fn, params: {'t': TenantContext.id});
    } catch (_) {
      failed = true;
    }
    if (failed && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(S.of(context).t('generic_error'))));
    }
    _poll();
  }

  Future<void> _undoJob(Map<String, dynamic> j) async {
    final plan = await ServerPlaylist.undoPlan(j);
    final rm = plan['remove']!;
    final sk = plan['skipped']!;
    if (!mounted) return;
    if (rm.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(sk.isEmpty
              ? S.of(context).t('im_none_made')
              : S.of(context).t('im_all_students').replaceAll('{n}', '${sk.length}'))));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).t('im_cancel_title')),
        content: Text(
            S.of(context).t('im_cancel_body').replaceAll('{nl}', '\n').replaceAll('{t}', '${j['title']}').replaceAll('{n}', '${rm.length}') +
            (sk.isEmpty ? '' : S.of(context).t('im_cancel_skip').replaceAll('{nl}', '\n').replaceAll('{n}', '${sk.length}'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(S.of(context).t('im_no'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(S.of(context).t('im_delete'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final removed = await ServerPlaylist.undo(rm);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(removed == 0
                ? S.of(context).t('generic_error')
                : S.of(context)
                    .t('im_deleted_n')
                    .replaceAll('{n}', '$removed'))));
      }
    } catch (_) {
      // A failed undo used to say nothing at all.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(S.of(context).t('generic_error'))));
      }
    }
    _poll();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    final job = ImportJob.instance;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('imports_title'))),
      body: AnimatedBuilder(
        animation: job,
        builder: (context, _) {
          final total = job.rows.length;
          final done = job.done;
          final srcs = (_books?['sources'] as List?) ?? const [];
          final running = [
            for (final x in srcs)
              if (x is Map && x['enabled'] == true) Map<String, dynamic>.from(x),
          ];
          return ListView(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 16), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(S.of(context).t('im_books_title'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 8),
                  if (_booksDown) ...[
                    Row(children: [
                      Icon(Icons.wifi_off_rounded, size: 16, color: scheme.error),
                      const SizedBox(width: 6),
                      Expanded(
                          child: Text(S.of(context).t('generic_error'),
                              style: TextStyle(fontSize: 12, color: scheme.error))),
                      TextButton(onPressed: () => _poll(), child: Text(s.t('retry'))),
                    ]),
                    const SizedBox(height: 6),
                  ],
                  if (_booksMissing)
                    Text(S.of(context).t('im_need_p42'))
                  else if (_books == null)
                    _booksDown ? const SizedBox.shrink() : const LinearProgressIndicator()
                  else ...[
                    Text(S.of(context).t('im_books_count').replaceAll('{b}', '${_books!['books']}').replaceAll('{r}', '${_books!['review']}')),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 4, children: [
                      FilledButton(
                          onPressed: () => _bookAction('book_import_start'),
                          child: Text(S.of(context).t('im_all_sources'))),
                      OutlinedButton(
                          onPressed: () => _bookAction('book_import_pause'),
                          child: Text(s.t('bg_stop'))),
                    ]),
                    const SizedBox(height: 8),
                    for (final x in srcs)
                      if (x is Map)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${x['label']}',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              '${x['status']}  ·  ${x['imported']}${x['error'] != null ? '  ·  ${x['error']}' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                          trailing: Icon(
                              x['enabled'] == true ? Icons.sync : Icons.check_circle_outline,
                              color: x['enabled'] == true ? scheme.primary : Colors.grey),
                        ),
                    if (running.isEmpty) const SizedBox.shrink(),
                  ],
                ]),
              ),
            ),
            const SizedBox(height: 10),
            for (final j in _plJobs)
              Card(
                child: ListTile(
                  title: Text(S.of(context).t('im_pl_title').replaceAll('{t}', '${j['title'] == '' ? '' : j['title']}'),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                            value: ((j['total'] as num?) ?? 0) > 0
                                ? (((j['done'] as num?) ?? 0) + ((j['failed'] as num?) ?? 0)) /
                                    (j['total'] as num)
                                : 0),
                        const SizedBox(height: 4),
                        Text(
                            '${j['status']}  ·  ${j['done']}/${j['total']}${((j['failed'] as num?) ?? 0) > 0 ? S.of(context).t('im_failed_part').replaceAll('{n}', '${j['failed']}') : ''}',
                            style: const TextStyle(fontSize: 12)),
                        Builder(builder: (_) {
                          final its = (j['items'] as List?) ?? const [];
                          final cur = its.firstWhere(
                              (i) => i is Map && (i['state'] == 'wait' || i['state'] == 'enrich'),
                              orElse: () => null);
                          final txt = cur is Map
                              ? '${cur['note'] ?? ''}'.isEmpty
                                  ? '${cur['url'] ?? ''}'
                                  : '${cur['note']}'
                              : '${j['last_error'] ?? ''}';
                          return txt.isEmpty
                              ? const SizedBox.shrink()
                              : Text(txt,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11));
                        }),
                      ]),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (j['status'] != 'running' && j['status'] != 'queued')
                      TextButton(
                          onPressed: () => _undoJob(j),
                          child: Text(S.of(context).t('im_cancel_title'))),
                    (j['status'] == 'running' || j['status'] == 'queued')
                      ? OutlinedButton(
                          onPressed: () async {
                            try {
                              await ServerPlaylist.stop('${j['id']}');
                            } catch (_) {
                              if (mounted) _say();
                            }
                            _poll();
                          },
                          child: Text(s.t('bg_stop')))
                      : (j['status'] == 'stopped' || ((j['failed'] as num?) ?? 0) > 0)
                          ? FilledButton(
                              onPressed: () async {
                                try {
                                  await ServerPlaylist.resume('${j['id']}');
                                } catch (_) {
                                  if (mounted) _say();
                                }
                                _poll();
                              },
                              child: Text(S.of(context).t('im_continue')))
                          : const Icon(Icons.check_circle_outline),
                  ]),
                ),
              ),
            for (final j in _jobs)
              Card(
                child: ListTile(
                  title: Text('${j['title'] == '' ? j['kind'] : j['title']}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                            value: ((j['total'] as num?) ?? 0) > 0
                                ? ((j['cursor'] as num?) ?? 0) / (j['total'] as num)
                                : 0),
                        const SizedBox(height: 4),
                        Text(
                            '${j['status']}  ·  ${j['done']}/${j['total']}${((j['failed'] as num?) ?? 0) > 0 ? S.of(context).t('im_failed_part').replaceAll('{n}', '${j['failed']}') : ''}',
                            style: const TextStyle(fontSize: 12)),
                      ]),
                  trailing: (j['status'] == 'running' || j['status'] == 'queued')
                      ? OutlinedButton(
                          onPressed: () async {
                            try {
                              await ServerImport.stop('${j['id']}');
                            } catch (_) {
                              if (mounted) _say();
                            }
                            _poll();
                          },
                          child: Text(s.t('bg_stop')))
                      : (j['status'] == 'stopped' || j['status'] == 'error')
                          ? FilledButton(
                              onPressed: () async {
                                try {
                                  await ServerImport.start('${j['id']}');
                                } catch (_) {
                                  if (mounted) _say();
                                }
                                _poll();
                              },
                              child: Text(S.of(context).t('im_continue')))
                          : const Icon(Icons.check_circle_outline),
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(S.of(context).t('im_courses_title'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 8),
                  if (total == 0)
                    Text(S.of(context).t('im_nothing'))
                  else ...[
                    LinearProgressIndicator(value: total == 0 ? 0 : done / total),
                    const SizedBox(height: 6),
                    Text('$done / $total  ${job.running ? S.of(context).t('im_running') : (job.hasPending ? S.of(context).t('im_paused') : S.of(context).t('im_finished'))}'),
                    if (job.progress.isNotEmpty)
                      Text(job.progress, maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 8),
                    Row(children: [
                      if (job.running)
                        FilledButton(onPressed: job.stop, child: Text(s.t('bg_stop')))
                      else if (job.hasPending)
                        FilledButton(
                            onPressed: () => job.start(s),
                            child: Text(s.t('yt_import_btn'))),
                    ]),
                  ],
                ]),
              ),
            ),
          ]);
        },
      ),
    );
  }
}
