import 'package:flutter/material.dart';

import '../../core/course_source.dart';
import 'auto_category.dart';
import 'data/admin_tools_repo.dart';
import 'import_job.dart';
import 'server_import.dart';

/// Review step before the bulk playlist import: every playlist is an item,
/// tap one to see its data and set its source and license (المصدر والترخيص).
/// Pops true when the admin confirms the import.
class PlaylistReviewScreen extends StatefulWidget {
  const PlaylistReviewScreen({super.key, required this.job});
  final ImportJob job;

  @override
  State<PlaylistReviewScreen> createState() => _PlaylistReviewScreenState();
}

class _PlaylistReviewScreenState extends State<PlaylistReviewScreen> {
  final Map<String, Map<String, dynamic>> _info = {};
  bool _loading = true;
  bool _noPreview = false;
  bool _publish = false;

  List<ImportRow> get _rows =>
      widget.job.rows.where((r) => r.status == 'wait').toList();

  @override
  void initState() {
    super.initState();
    _suggest();
    _load();
  }

  List<String> _existing = [];

  /// Per-row category suggestion from the title (only rows with no category).
  Future<void> _suggest() async {
    try {
      _existing = [
        for (final c in await AdminToolsRepository.fetchCategories()) if (c['kind'] == 'category') '${c['name']}'
      ];
    } catch (_) {}
    for (final r in _rows) {
      if (r.category.trim().isEmpty) {
        r.category = AutoCategory.suggest(r.title, existing: _existing);
      }
    }
    if (mounted) setState(() {});
  }

  Future<String?> _pickCategory() async {
    final names = <String>{..._existing, ...AutoCategory.allNames()}.toList()..sort();
    final ctl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final q = ctl.text.trim().toLowerCase();
        final list = names.where((n) => q.isEmpty || n.toLowerCase().contains(q)).toList();
        return AlertDialog(
          title: const Text('اختر التصنيف'),
          content: SizedBox(
            width: double.maxFinite,
            height: 420,
            child: Column(children: [
              TextField(
                controller: ctl,
                onChanged: (_) => set(() {}),
                decoration: const InputDecoration(hintText: 'ابحث أو اكتب تصنيف جديد'),
              ),
              if (q.isNotEmpty && !names.any((n) => n.toLowerCase() == q))
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.add),
                  title: Text('تصنيف جديد: ${ctl.text.trim()}'),
                  onTap: () => Navigator.pop(ctx, ctl.text.trim()),
                ),
              Expanded(
                child: ListView(children: [
                  for (final n in list)
                    ListTile(dense: true, title: Text(n), onTap: () => Navigator.pop(ctx, n)),
                ]),
              ),
            ]),
          ),
        );
      }),
    );
  }

  Future<void> _bulkCategory() async {
    final c = await _pickCategory();
    if (c == null || c.isEmpty || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text('تغيير تصنيف كل القوائم (${_rows.length}) إلى "$c"؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تغيير')),
        ],
      ),
    );
    if (ok != true) return;
    for (final r in _rows) {
      r.category = c;
    }
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final urls = [for (final r in _rows) r.url];
    for (var i = 0; i < urls.length; i += 30) {
      final chunk = urls.sublist(i, i + 30 > urls.length ? urls.length : i + 30);
      final res = await ServerPlaylist.preview(chunk);
      if (res == null) {
        _noPreview = true;
        break;
      }
      for (final m in res) {
        _info['${m['url']}'] = m;
      }
      if (mounted) setState(() {});
    }
    if (mounted) setState(() => _loading = false);
  }

  String _autoSource(ImportRow r) {
    final a = courseSourceLine(null, '${_info[r.url]?['channel'] ?? ''}');
    if (a.isNotEmpty) return a;
    // No preview (bad link etc.): known sources are recognised by title / link.
    final t = r.title.trim();
    final u = r.url.toLowerCase();
    if (RegExp(r'^MIT\b', caseSensitive: true).hasMatch(t) || u.contains('ocw.mit.edu')) {
      return courseSourceLine(null, 'MIT OpenCourseWare');
    }
    if (RegExp(r'^(Open )?Yale\b', caseSensitive: false).hasMatch(t) || u.contains('oyc.yale.edu')) {
      return courseSourceLine(null, 'Open Yale');
    }
    if (RegExp(r'^Khan Academy', caseSensitive: false).hasMatch(t) || u.contains('khanacademy.org')) {
      return courseSourceLine(null, 'Khan Academy');
    }
    return '';
  }

  String _sourceOf(ImportRow r) => r.source ?? _autoSource(r);

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: const Text('مراجعة القوائم قبل الاستيراد')),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: rows.isEmpty
                  ? null
                  : () {
                      for (final r in rows) {
                        r.publish = _publish;
                        if (r.source == null && _autoSource(r).isNotEmpty) r.source = _autoSource(r);
                      }
                      Navigator.of(context).pop(true);
                    },
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text('تأكيد واستيراد الكل (${rows.length})'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: OutlinedButton.icon(
              onPressed: rows.isEmpty ? null : _bulkCategory,
              icon: const Icon(Icons.category_outlined),
              label: const Text('تغيير التصنيف للكل'),
            ),
          ),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            value: _publish,
            onChanged: (v) => setState(() => _publish = v),
            title: const Text('نشر الكورسات تلقائيًا بعد الاستيراد'),
            subtitle: const Text(
                'مقفول = تتحفظ كمسودة (الطلاب مش بيشوفوها). شغّله عشان تظهر في الرئيسية فورًا.'),
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_noPreview)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                  'بيانات القوائم مش متاحة لسه (حدّث دالة playlist-import). تقدر تضبط المصدر والترخيص برضه.'),
            ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
                'اضغط على أي قائمة لعرض بياناتها وتعديل المصدر والترخيص. المصدر بيتعبى تلقائي لـ MIT وYale وKhan.'),
          ),
          for (final r in rows) _tile(r),
        ],
      ),
    );
  }

  Widget _tile(ImportRow r) {
    final m = _info[r.url];
    final title = r.title.isNotEmpty ? r.title : '${m?['title'] ?? r.url}';
    final err = m?['error'];
    final src = _sourceOf(r);
    final sub = <String>[
      if (err == 'bad_link') 'الرابط مش قائمة تشغيل يوتيوب: ${r.url}' else if (err != null) 'مشكلة: $err',
      if (m != null && m['channel'] != null) '${m['channel']}',
      if (m != null && m['count'] != null) '${m['count']} فيديو',
      r.category.isNotEmpty ? 'التصنيف: ${r.category}' : 'التصنيف: غير محدد',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: ListTile(
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
            '$sub\n${src.isEmpty ? 'المصدر والترخيص: غير محدد' : src}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis),
        isThreeLine: true,
        onTap: () async {
          await Navigator.of(context).push<void>(MaterialPageRoute<void>(
              builder: (_) => _PlaylistDetail(
                  row: r, info: m, auto: _autoSource(r), pick: _pickCategory)));
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

class _PlaylistDetail extends StatefulWidget {
  const _PlaylistDetail({required this.row, required this.info, required this.auto, required this.pick});
  final Future<String?> Function() pick;
  final ImportRow row;
  final Map<String, dynamic>? info;
  final String auto;

  @override
  State<_PlaylistDetail> createState() => _PlaylistDetailState();
}

class _PlaylistDetailState extends State<_PlaylistDetail> {
  late final TextEditingController _c =
      TextEditingController(text: widget.row.source ?? widget.auto);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _save() {
    final t = _c.text.trim();
    widget.row.source = (t == widget.auto) ? null : t;
    Navigator.of(context).pop();
  }

  Widget _kv(String k, Object? v) {
    final t = '${v ?? ''}'.trim();
    if (t.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: '$k: ', style: const TextStyle(fontWeight: FontWeight.w700)),
        TextSpan(text: t),
      ])),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final m = widget.info;
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل القائمة')),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: _save, child: const Text('حفظ')),
          ),
          const SizedBox(height: 8),
          _kv('العنوان', r.title.isNotEmpty ? r.title : m?['title']),
          _kv('القناة', m?['channel']),
          _kv('عدد الفيديوهات', m?['count']),
          _kv('تاريخ النشر', m?['published']),
          ListTile(
            dense: true,
            title: Text('التصنيف: ${r.category.isEmpty ? 'غير محدد' : r.category}'),
            trailing: TextButton(
              onPressed: () async {
                final c = await widget.pick();
                if (c != null && c.isNotEmpty) setState(() => r.category = c);
              },
              child: const Text('تغيير'),
            ),
          ),
          _kv('اللغة', r.language),
          _kv('المستوى', r.level),
          _kv('الرابط', r.url),
          _kv('الوصف', m?['description']),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: TextField(
              controller: _c,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(
                labelText: 'المصدر والترخيص',
                hintText: 'مثال: المصدر: MIT OpenCourseWare · CC BY-NC-SA 4.0',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (widget.auto.isNotEmpty)
              OutlinedButton(
                  onPressed: () => setState(() => _c.text = widget.auto),
                  child: const Text('الافتراضي التلقائي')),
            OutlinedButton(
                onPressed: () => setState(() => _c.text = ''),
                child: const Text('بدون مصدر')),
          ]),
        ],
      ),
    );
  }
}
