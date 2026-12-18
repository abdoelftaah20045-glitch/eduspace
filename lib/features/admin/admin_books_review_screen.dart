import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/tenant.dart';
import '../library/books_shelf.dart';
import '../library/data/library_repo.dart';


/// Strict rights rule (same as the server): explicit CC0 / CC BY / CC BY-SA /
/// public domain only. NC, ND, unknown, "verify", per-page labels fail.
bool rightsOk(String lic, String? url, String source) {
  if (source.toLowerCase().contains('wikisource')) return false;
  final t = lic.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  final u = (url ?? '').toLowerCase();
  if (RegExp(r'creativecommons\.org/publicdomain/(zero|mark)/').hasMatch(u)) return true;
  if (RegExp(r'creativecommons\.org/licenses/by(-sa)?/').hasMatch(u)) return true;
  if (u.contains('creativecommons.org/')) return false;
  if (RegExp(r'creativecommons\.org/publicdomain/(zero|mark)/').hasMatch(t) ||
      RegExp(r'creativecommons\.org/licenses/by(-sa)?/').hasMatch(t)) {
    return true;
  }
  if (t.isEmpty ||
      RegExp(r'non ?-?commercial|no ?-?deriv|\bnc\b|\bnd\b|by-nc|by-nd|all rights|unknown|review|licen[cs]e per|verify|/|\bor\b').hasMatch(t)) {
    return false;
  }
  return RegExp(r'^(cc0( 1\.0)?|public domain( \(cc0\))?|public domain mark( 1\.0)?)$').hasMatch(t) ||
      RegExp(r'^cc[ -]by([ -]sa)?( [0-9.]+)?$').hasMatch(t) ||
      RegExp(r'^creative commons attribution([ -]share ?alike)?( licen[cs]e)?( [0-9.]+)?$').hasMatch(t);
}

/// Admin: books waiting in status 'review'. Filter by source / licence, then
/// approve or delete one book or everything in the current filter.
class AdminBooksReviewScreen extends StatefulWidget {
  const AdminBooksReviewScreen({super.key});

  @override
  State<AdminBooksReviewScreen> createState() => _AdminBooksReviewScreenState();
}

class _AdminBooksReviewScreenState extends State<AdminBooksReviewScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  List<LibraryItem> _items = [];
  Map<String, int> _sources = {};
  Map<String, int> _licenses = {};
  int _total = 0;
  String? _source;
  String? _license;
  String _q = '';
  bool _loading = true;
  bool _failed = false;
  bool _busy = false;
  final Set<String> _sel = {};

  @override
  void initState() {
    super.initState();
    _load(counts: true);
  }

  dynamic _filter(dynamic q) {
    var r = q.eq('tenant_id', TenantContext.id).eq('kind', 'book').eq('status', 'review');
    if (_source != null) r = r.eq('source', _source!);
    if (_license != null) r = r.eq('license', _license!);
    final safe = _q.replaceAll(',', ' ').replaceAll('(', ' ').replaceAll(')', ' ').trim();
    if (safe.isNotEmpty) r = r.ilike('title', '%$safe%');
    return r;
  }

  Future<void> _load({bool counts = false}) async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      if (counts) {
        final rows = await _c
            .from('library_items')
            .select('source, license')
            .eq('tenant_id', TenantContext.id)
            .eq('kind', 'book')
            .eq('status', 'review')
            .limit(5000);
        final src = <String, int>{};
        final lic = <String, int>{};
        for (final r in rows) {
          final s = ((r['source'] as String?) ?? '').trim();
          final l = ((r['license'] as String?) ?? '').trim();
          src[s] = (src[s] ?? 0) + 1;
          lic[l] = (lic[l] ?? 0) + 1;
        }
        _sources = src;
        _licenses = lic;
        _total = rows.length;
      }
      final rows = await _filter(_c.from('library_items').select('*')).order('created_at', ascending: false).limit(100);
      _items = [for (final r in rows as List) LibraryItem.fromMap(Map<String, dynamic>.from(r as Map))];
      _sel.removeWhere((id) => !_items.any((x) => x.id == id));
    } catch (_) {
      // A read that failed used to leave an empty list, which reads as "no
      // books waiting for review" - the one thing this screen must not say
      // when it does not know. Say the load failed and offer the retry.
      _failed = true;
    }
    if (mounted) setState(() => _loading = false);
  }


  Future<void> _auto() async {
    setState(() => _busy = true);
    try {
      final ok = <String>[];
      final bySrc = <String, int>{};
      var total = 0;
      for (var from = 0; from < 10000; from += 1000) {
        final rows = await _c
            .from('library_items')
            .select('id, source, license, rights_url')
            .eq('tenant_id', TenantContext.id)
            .eq('kind', 'book')
            .eq('status', 'review')
            .order('id')
            .range(from, from + 999);
        for (final r in rows) {
          total++;
          final src = ((r['source'] as String?) ?? '').trim();
          if (rightsOk((r['license'] as String?) ?? '', r['rights_url'] as String?, src)) {
            ok.add(r['id'] as String);
            bySrc[src] = (bySrc[src] ?? 0) + 1;
          }
        }
        if (rows.length < 1000) break;
      }
      if (!mounted) return;
      final go = await _confirm(
        _t('br_auto_title'),
        _t('br_auto_body', {
          't': '$total',
          'o': '${ok.length}',
          'r': '${total - ok.length}',
          's': bySrc.entries.map((e) => '${e.key.isEmpty ? _t('br_none') : e.key}: ${e.value}').join('\n'),
        }),
      );
      if (!go || ok.isEmpty) return;
      // Read back what actually changed. A scoped admin without library write
      // gets zero rows and no error, so announcing the planned count as done
      // would be worse than an error.
      var changed = 0;
      for (var i = 0; i < ok.length; i += 150) {
        final part = ok.sublist(i, i + 150 > ok.length ? ok.length : i + 150);
        final done = await _c
            .from('library_items')
            .update({'status': 'published'})
            .inFilter('id', part)
            .select('id');
        changed += (done as List).length;
      }
      _snack(changed == 0
          ? _t('br_error')
          : _t('br_published_n', {'n': '$changed'}));
    } catch (_) {
      _snack(_t('br_error'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load(counts: true);
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<bool> _confirm(String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(_t('br_confirm'))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _one(LibraryItem b, bool approve) async {
    try {
      // The row is read back: a filtered update or delete answers success and
      // changes nothing, and dropping the book from this list would show the
      // admin a book as handled while it is still waiting in review.
      final dynamic done = approve
          ? await _c
              .from('library_items')
              .update({'status': 'published'})
              .eq('id', b.id)
              .select('id')
          : await _c
              .from('library_items')
              .delete()
              .eq('id', b.id)
              .select('id');
      if ((done as List).isEmpty) {
        _snack(_t('br_error'));
        return;
      }
      _items.removeWhere((x) => x.id == b.id);
      if (mounted) setState(() {});
    } catch (_) {
      _snack(_t('br_error'));
    }
  }

  Future<void> _selected(bool approve) async {
    final ids = _sel.toList();
    if (ids.isEmpty) return;
    final ok = await _confirm(
      approve ? _t('br_publish_sel_q', {'n': '${ids.length}'}) : _t('br_delete_sel_q', {'n': '${ids.length}'}),
      approve ? _t('br_will_show') : _t('br_will_delete'),
    );
    if (!ok) return;
    setState(() => _busy = true);
    // The bulk call reports success even when it changes nothing, so the rows
    // are read back: a partial result must not be announced as a full one.
    var changed = 0;
    var failed = false;
    try {
      for (var i = 0; i < ids.length; i += 150) {
        final part = ids.sublist(i, i + 150 > ids.length ? ids.length : i + 150);
        final done = approve
            ? await _c
                .from('library_items')
                .update({'status': 'published'})
                .inFilter('id', part)
                .select('id')
            : await _c
                .from('library_items')
                .delete()
                .inFilter('id', part)
                .select('id');
        changed += (done as List).length;
      }
    } catch (_) {
      failed = true;
    }
    if (failed || changed < ids.length) {
      // Keep the selection: the admin can see what is left and try again.
      _snack(_t('br_error'));
    } else {
      _sel.clear();
      _snack(approve ? _t('br_published') : _t('br_deleted'));
    }
    if (mounted) setState(() => _busy = false);
    await _load(counts: true);
  }

  Future<void> _all(bool approve) async {
    final count = (_source == null && _license == null && _q.isEmpty)
        ? _total
        : null;
    final what = [
      if (_source != null) _t('br_f_source', {'v': _source!.isEmpty ? _t('br_none') : _source!}),
      if (_license != null) _t('br_f_license', {'v': _license!.isEmpty ? _t('br_none') : _license!}),
      if (_q.isNotEmpty) _t('br_f_search', {'v': _q}),
      if (count != null) _t('br_f_all', {'n': '$count'}),
    ].join('\n');
    final ok = await _confirm(
      approve ? _t('br_publish_all_q') : _t('br_delete_all_q'),
      '$what\n\n${approve ? _t('br_will_show') : _t('br_will_delete')}',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final q = approve
          ? _filter(_c.from('library_items').update({'status': 'published'}))
          : _filter(_c.from('library_items').delete());
      final dynamic done = await q.select('id');
      final changed = (done as List).length;
      _snack(changed == 0
          ? _t('br_error')
          : (approve ? _t('br_published') : _t('br_deleted')));
    } catch (_) {
      _snack(_t('br_error'));
    }
    if (mounted) setState(() => _busy = false);
    await _load(counts: true);
  }

  Widget _chips(String label, Map<String, int> m, String? sel, void Function(String?) on) {
    final keys = m.keys.toList()..sort((a, b) => m[b]!.compareTo(m[a]!));
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: ChoiceChip(label: Text(_t('br_chip_all', {'l': label})), selected: sel == null, onSelected: (_) => on(null)),
          ),
          for (final k in keys.take(14))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: ChoiceChip(
                label: Text('${k.isEmpty ? _t('br_none') : (k.length > 28 ? k.substring(0, 28) : k)} (${m[k]})'),
                selected: sel == k,
                onSelected: (_) => on(k),
              ),
            ),
        ],
      ),
    );
  }

  String _t(String k, [Map<String, String>? a]) {
    var v = S.of(context).t(k).replaceAll('{nl}', '\n');
    a?.forEach((x, y) => v = v.replaceAll('{$x}', y));
    return v;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_t('br_title', {'n': '$_total'}))),
      body: Column(children: [
        if (_busy) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: TextField(
            decoration: InputDecoration(
                hintText: _t('br_search_hint'), isDense: true, border: const OutlineInputBorder()),
            onSubmitted: (v) {
              _q = v;
              _load();
            },
          ),
        ),
        _chips(_t('br_l_source'), _sources, _source, (v) {
          _source = v;
          _load();
        }),
        _chips(_t('br_l_license'), _licenses, _license, (v) {
          _license = v;
          _load();
        }),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.tonal(
                onPressed: _busy ? null : _auto, child: Text(_t('br_auto_btn'))),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Row(children: [
            Expanded(
              child: FilledButton(
                  onPressed: _busy ? null : () => _all(true), child: Text(_t('br_pub_shown'))),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                  onPressed: _busy ? null : () => _all(false), child: Text(_t('br_del_shown'))),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(
                  onPressed: _busy || _items.isEmpty
                      ? null
                      : () => setState(() {
                            if (_sel.length >= _items.length) {
                              _sel.clear();
                            } else {
                              _sel
                                ..clear()
                                ..addAll(_items.map((x) => x.id));
                            }
                          }),
                  child: Text(_sel.length >= _items.length && _items.isNotEmpty
                      ? _t('br_clear_sel')
                      : _t('br_select_all', {'n': '${_items.length}'}))),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                  onPressed: _busy || _sel.isEmpty ? null : () => _selected(true),
                  child: Text(_t('br_pub_sel', {'n': '${_sel.length}'}))),
            ),
          ]),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _failed
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_t('generic_error'),
                                textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () => _load(counts: true),
                              child: Text(_t('retry')),
                            ),
                          ],
                        ),
                      ),
                    )
              : _items.isEmpty
                  ? Center(child: Text(_t('br_empty')))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 40),
                      itemCount: _items.length,
                      itemBuilder: (c, i) {
                        final b = _items[i];
                        return ListTile(
                          dense: true,
                          leading: Checkbox(
                              value: _sel.contains(b.id),
                              onChanged: (v) => setState(() {
                                    if (v == true) {
                                      _sel.add(b.id);
                                    } else {
                                      _sel.remove(b.id);
                                    }
                                  })),
                          title: Text(b.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                              [b.source, b.license].where((x) => x.isNotEmpty).join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            IconButton(
                                icon: const Icon(Icons.check_circle_outline),
                                onPressed: () => _one(b, true)),
                            IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _one(b, false)),
                          ]),
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(builder: (_) => BookReaderScreen(item: b))),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}
