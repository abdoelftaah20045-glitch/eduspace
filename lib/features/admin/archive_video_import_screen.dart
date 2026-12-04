import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/admin_repo.dart';

/// Internet Archive video import (official public API, no page scraping).
/// Only items whose licenseurl is Creative Commons or public domain are
/// imported; unlicensed and lending-only items are refused. One item = one
/// draft course, each video file = one lesson. The source/license line is
/// filled from the item's licenseurl.
class ArchiveVideoImportScreen extends StatefulWidget {
  const ArchiveVideoImportScreen({super.key});

  @override
  State<ArchiveVideoImportScreen> createState() => _ArchiveVideoImportScreenState();
}

class _Item {
  _Item(this.id, this.title, this.creator, {this.picked = true});
  final String id;
  final String title;
  final String creator;
  bool picked;
  String status = '';
}

class _ArchiveVideoImportScreenState extends State<ArchiveVideoImportScreen> {
  final _q = TextEditingController();
  final _paste = TextEditingController();
  final List<_Item> _items = [];
  bool _busy = false;
  String _msg = '';

  @override
  void dispose() {
    _q.dispose();
    _paste.dispose();
    super.dispose();
  }

  static bool _licenseOk(String u) {
    final l = u.toLowerCase();
    return l.contains('creativecommons.org/licenses/') ||
        l.contains('creativecommons.org/publicdomain/');
  }

  static String _licenseName(String u) {
    final l = u.toLowerCase();
    final m = RegExp(r'creativecommons\.org/licenses/([a-z\-]+)/([0-9.]+)').firstMatch(l);
    if (m != null) return 'CC ${m.group(1)!.toUpperCase()} ${m.group(2)}';
    if (l.contains('publicdomain/zero')) return 'CC0 1.0';
    if (l.contains('publicdomain')) return 'Public domain';
    return '';
  }

  static String _s(dynamic v) {
    if (v is List) return v.isEmpty ? '' : '${v.first}';
    return '${v ?? ''}';
  }

  Future<Map<String, dynamic>> _json(Uri u) async {
    final r = await http.get(u).timeout(const Duration(seconds: 30));
    return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  }

  Future<void> _search(String extra) async {
    setState(() {
      _busy = true;
      _msg = '';
    });
    try {
      final q = _q.text.replaceAll(RegExp(r'[^\w\u0600-\u06FF\s\-]'), ' ').trim();
      var lq = 'mediatype:movies AND (licenseurl:*creativecommons* OR licenseurl:*publicdomain*)';
      if (extra.isNotEmpty) {
        lq = '$extra AND $lq';
      } else if (q.isNotEmpty) {
        lq = '(title:($q) OR subject:($q)) AND $lq';
      } else {
        setState(() => _busy = false);
        return;
      }
      final d = await _json(Uri.https('archive.org', '/advancedsearch.php', {
        'q': lq,
        'fl[]': ['identifier', 'title', 'creator'],
        'rows': '60',
        'sort[]': 'downloads desc',
        'output': 'json',
      }));
      final docs = (d['response']?['docs'] as List?) ?? const [];
      setState(() {
        _items
          ..clear()
          ..addAll([
            for (final x in docs)
              _Item(_s(x['identifier']), _s(x['title']), _s(x['creator']), picked: false)
          ]);
        _msg = _items.isEmpty ? S.of(context).t('av_no_results') : '';
      });
    } catch (e) {
      setState(() => _msg = S.of(context).t('av_search_fail').replaceAll('{e}', '$e'));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _addPasted() async {
    final t = _paste.text.trim();
    if (t.isEmpty) return;
    final m = RegExp(r'archive\.org/(?:details|download)/([^/?#\s]+)').firstMatch(t);
    final id = m != null ? m.group(1)! : t.split(RegExp(r'\s+')).first;
    setState(() {
      _busy = true;
      _msg = '';
    });
    try {
      final meta = await _json(Uri.https('archive.org', '/metadata/$id'));
      final md = (meta['metadata'] as Map?) ?? const {};
      if (md.isEmpty) {
        setState(() => _msg = S.of(context).t('av_not_found'));
      } else if (_s(md['mediatype']) == 'collection') {
        await _search('collection:$id');
        return;
      } else {
        setState(() {
          if (!_items.any((e) => e.id == id)) {
            _items.insert(0, _Item(id, _s(md['title']), _s(md['creator'])));
          }
          _paste.clear();
        });
      }
    } catch (e) {
      setState(() => _msg = S.of(context).t('av_read_fail').replaceAll('{e}', '$e'));
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Returns a short status text.
  Future<String> _importOne(_Item it) async {
    final db = Supabase.instance.client;
    final meta = await _json(Uri.https('archive.org', '/metadata/${it.id}'));
    final md = (meta['metadata'] as Map?) ?? const {};
    final lic = _s(md['licenseurl']);
    if (!_licenseOk(lic)) return S.of(context).t('av_lic_reject');
    if (_s(md['access-restricted-item']).toLowerCase() == 'true') {
      return S.of(context).t('av_lic_restricted');
    }
    // Video files: one per base name, best derivative first.
    const pref = ['h.264', 'mpeg4', 'h.264 ia', '512kb mpeg4'];
    final best = <String, Map>{};
    for (final f in (meta['files'] as List? ?? const [])) {
      if (f is! Map) continue;
      final name = '${f['name'] ?? ''}';
      if (!name.toLowerCase().endsWith('.mp4')) continue;
      final bn = name
          .replaceAll(RegExp(r'\.mp4$', caseSensitive: false), '')
          .replaceAll(RegExp(r'(\.ia|_512kb)$', caseSensitive: false), '');
      final rank = pref.indexOf('${f['format'] ?? ''}'.toLowerCase());
      final cur = best[bn];
      final curRank = cur == null ? 99 : pref.indexOf('${cur['format'] ?? ''}'.toLowerCase());
      if (cur == null || (rank >= 0 && (curRank < 0 || rank < curRank))) best[bn] = f;
    }
    final files = best.values.toList()
      ..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
    if (files.isEmpty) return S.of(context).t('av_no_mp4');

    final title = _s(md['title']).isEmpty ? it.id : _s(md['title']);
    final creator = _s(md['creator']);
    // Duplicate guard: same item already imported, or same title + teacher.
    final dupe = await db
        .from('lessons')
        .select('course_id')
        .ilike('media_url', '%archive.org/download/${it.id}/%')
        .limit(1);
    if ((dupe as List).isNotEmpty) return S.of(context).t('av_dupe');
    final same = await db
        .from('courses')
        .select('id')
        .ilike('title', title.replaceAll(RegExp(r'[%_]'), ' '))
        .ilike('instructor_name', creator.isEmpty ? '%' : creator.replaceAll(RegExp(r'[%_]'), ' '))
        .limit(1);
    if ((same as List).isNotEmpty) return S.of(context).t('av_same_course');

    double secs(dynamic v) {
      final t = '${v ?? ''}';
      if (t.contains(':')) {
        var total = 0.0;
        for (final p in t.split(':')) {
          total = total * 60 + (double.tryParse(p) ?? 0);
        }
        return total;
      }
      return double.tryParse(t) ?? 0;
    }

    final total = files.fold<double>(0, (a, f) => a + secs(f['length']));
    final hours = total / 3600;
    final note = S.of(context)
        .t('av_source')
        .replaceAll('{l}', _licenseName(lic))
        .replaceAll('{id}', it.id);
    final base = <String, dynamic>{
      'title': title,
      'description': _s(md['description']).replaceAll(RegExp(r'<[^>]*>'), ' ').trim().isEmpty
          ? '${creator.isEmpty ? '' : '$creator - '}${S.of(context).t('av_lessons_n').replaceAll('{n}', '${files.length}')}'
          : _s(md['description']).replaceAll(RegExp(r'<[^>]*>'), ' ').trim(),
      'field': '',
      'instructor_name': creator,
      'cover_url': 'https://archive.org/services/img/${it.id}',
      'hours': double.parse(hours.toStringAsFixed(1)),
      'price': 0,
      'status': 'draft',
    };
    String courseId;
    try {
      courseId = await AdminRepository.createCourse({...base, 'source_note': note});
    } catch (_) {
      courseId = await AdminRepository.createCourse(base);
    }
    try {
      await AdminRepository.addSection(courseId, title, 0);
      final secs0 = await AdminRepository.fetchSections(courseId);
      final sectionId = secs0.first['id'] as String;
      final rows = <Map<String, dynamic>>[];
      for (var i = 0; i < files.length; i++) {
        final f = files[i];
        final name = '${f['name']}';
        final ft = '${f['title'] ?? ''}'.trim();
        final sec = secs(f['length']);
        rows.add({
          'course_id': courseId,
          'section_id': sectionId,
          'title': ft.isNotEmpty
              ? ft
              : name.replaceAll(RegExp(r'\.mp4$', caseSensitive: false), '').replaceAll('_', ' '),
          'type': 'video',
          'content': '',
          'media_url': 'https://archive.org/download/${it.id}/${Uri.encodeComponent(name)}',
          'duration_seconds': sec > 0 ? sec.round() : null,
          'sort_order': i,
        });
      }
      for (var i = 0; i < rows.length; i += 50) {
        await db.from('lessons').insert(rows.skip(i).take(50).toList());
      }
    } catch (e) {
      try {
        await AdminRepository.deleteCourse(courseId);
      } catch (_) {}
      rethrow;
    }
    return S.of(context).t('av_done_draft').replaceAll('{n}', '${files.length}');
  }

  Future<void> _importAll() async {
    final todo = _items.where((e) => e.picked && e.status.isEmpty).toList();
    if (todo.isEmpty) return;
    setState(() => _busy = true);
    for (final it in todo) {
      setState(() => it.status = '...');
      try {
        final r = await _importOne(it);
        if (mounted) setState(() => it.status = r);
      } catch (e) {
        if (mounted) setState(() => it.status = S.of(context).t('av_status_err').replaceAll('{e}', '$e'));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final n = _items.where((e) => e.picked && e.status.isEmpty).length;
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).t('av_title'))),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_busy || n == 0) ? null : _importAll,
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(S.of(context).t('av_import_sel').replaceAll('{n}', '$n')),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(S.of(context).t('av_help')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _q,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(''),
            decoration: InputDecoration(
              labelText: S.of(context).t('av_search_hint'),
              border: const OutlineInputBorder(),
              suffixIcon: TextButton(
                  onPressed: _busy ? null : () => _search(''), child: Text(S.of(context).t('av_search'))),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _paste,
            onSubmitted: (_) => _addPasted(),
            decoration: InputDecoration(
              labelText: S.of(context).t('av_paste_hint'),
              border: const OutlineInputBorder(),
              suffixIcon: TextButton(
                  onPressed: _busy ? null : _addPasted, child: Text(S.of(context).t('av_add'))),
            ),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
          if (_msg.isNotEmpty)
            Padding(padding: const EdgeInsets.all(8), child: Text(_msg)),
          for (final it in _items)
            CheckboxListTile(
              dense: true,
              value: it.picked,
              onChanged: (_busy || it.status.isNotEmpty)
                  ? null
                  : (v) => setState(() => it.picked = v ?? false),
              title: Text(it.title.isEmpty ? it.id : it.title,
                  maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${it.creator.isEmpty ? '' : '${it.creator} · '}${it.id}${it.status.isEmpty ? '' : '\n${it.status}'}'),
            ),
        ],
      ),
    );
  }
}
