import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/remote_ui.dart';
import '../home/home_blocks.dart';
import 'auto_category.dart';
import 'data/admin_repo.dart';
import 'data/admin_tools_repo.dart';

/// Admin: build the Home screen from blocks (banner, tiles, course rows,
/// categories, text). Saved to tenant_settings key ui_home; the app reads it.
class AdminHomeBuilderScreen extends StatefulWidget {
  const AdminHomeBuilderScreen({super.key});

  @override
  State<AdminHomeBuilderScreen> createState() => _AdminHomeBuilderScreenState();
}

const _typeNames = {
  'banner': 'hb_t_banner',
  'tiles': 'hb_t_tiles',
  'courses': 'hb_t_courses',
  'categories': 'hb_t_categories',
  'text': 'hb_t_text',
  'picked': 'hb_t_picked',
  'teacher': 'hb_t_teacher',
  'chips': 'hb_t_chips',
  'numbered': 'hb_t_numbered',
};
const _sourceNames = {
  'latest': 'hb_s_latest',
  'free': 'hb_s_free',
  'rated': 'hb_s_rated',
  'category': 'hb_s_category',
};
const _styleNames = {'row': 'hb_st_row', 'grid': 'hb_st_grid', 'list': 'hb_st_list'};

class _AdminHomeBuilderScreenState extends State<AdminHomeBuilderScreen> {
  late List<Map<String, dynamic>> _blocks;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _blocks = [for (final b in RemoteUi.homeBlocks) Map<String, dynamic>.from(b)];
    if (!RemoteUi.homeBlocksSet && _blocks.isEmpty) {
      _blocks = [
        for (final b in defaultHomeBlocks) Map<String, dynamic>.from(b),
      ];
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      RemoteUi.homeBlocksSet = true;
      RemoteUi.homeBlocks = [for (final b in _blocks) Map<String, dynamic>.from(b)];
      await AdminToolsRepository.saveSetting('ui_home', {'blocks': _blocks});
      RemoteUi.version.value++;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_t('hb_saved'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_t('hb_save_fail', {'e': '$e'}))));
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _add() async {
    final type = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(_t('hb_section_type')),
        children: [
          for (final e in _typeNames.entries)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, e.key), child: Text(_t(e.value))),
        ],
      ),
    );
    if (type == null) return;
    final b = <String, dynamic>{
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'type': type,
      'title': '',
      'enabled': true,
      'at': 1,
      'rows': 6,
      'style': 'row',
      'source': 'latest',
    };
    final ok = await _edit(b);
    if (ok == true) setState(() => _blocks.add(b));
  }

  String _tilesToText(Map<String, dynamic> b) => [
        for (final e in (b['items'] as List? ?? const []))
          if (e is Map) '${e['icon'] ?? ''}|${e['label'] ?? ''}|${e['link'] ?? ''}',
      ].join('\n');

  static const _screens = {
    'courses': 'hb_sc_courses',
    'lives': 'hb_sc_lives',
    'exams': 'hb_sc_exams',
    'library': 'hb_sc_library',
    'qbank': 'hb_sc_qbank',
    'schedule': 'hb_sc_schedule',
    'certs': 'hb_sc_certs',
    'support': 'hb_sc_support',
  };

  Future<String?> _pickImage() async {
    final f = await ImagePicker()
        .pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
    if (f == null) return null;
    try {
      return await AdminRepository.uploadCourseCover(
          fileName: f.name, bytes: await f.readAsBytes());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_t('hb_upload_fail', {'e': '$e'}))));
      }
      return null;
    }
  }

  List<Map<String, dynamic>>? _courseCache;
  Future<List<Map<String, dynamic>>> _courses() async =>
      _courseCache ??= await AdminRepository.fetchAllCourses();

  /// Multi-select with search; keeps the order the admin ticks them in.
  Future<List<String>?> _pickCourses(List<String> initial) async {
    final all = await _courses();
    if (!mounted) return null;
    final chosen = [...initial];
    var q = '';
    return showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final shown = [
            for (final c in all)
              if (q.isEmpty || '${c['title']}'.toLowerCase().contains(q.toLowerCase())) c
          ];
          return AlertDialog(
            title: Text(_t('hb_pick_courses', {'n': '${chosen.length}'})),
            content: SizedBox(
              width: double.maxFinite,
              height: 420,
              child: Column(children: [
                TextField(
                    decoration: InputDecoration(labelText: _t('hb_search')),
                    onChanged: (v) => setD(() => q = v)),
                Expanded(
                  child: ListView(children: [
                    for (final c in shown.take(200))
                      CheckboxListTile(
                        dense: true,
                        value: chosen.contains('${c['id']}'),
                        title: Text('${c['title']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                        onChanged: (v) => setD(() {
                          if (v == true) {
                            chosen.add('${c['id']}');
                          } else {
                            chosen.remove('${c['id']}');
                          }
                        }),
                      ),
                  ]),
                ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(_t('cancel'))),
              FilledButton(onPressed: () => Navigator.pop(ctx, chosen), child: Text(_t('done'))),
            ],
          );
        },
      ),
    );
  }

  Future<String?> _pickTeacher() async {
    final all = await _courses();
    if (!mounted) return null;
    final names = <String>{
      for (final c in all)
        if ('${c['instructor_name'] ?? ''}'.trim().isNotEmpty) '${c['instructor_name']}'.trim()
    }.toList()
      ..sort();
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(_t('hb_pick_teacher')),
        children: [
          SizedBox(
            width: double.maxFinite,
            height: 400,
            child: ListView(children: [
              for (final n in names)
                ListTile(dense: true, title: Text(n), onTap: () => Navigator.pop(ctx, n)),
            ]),
          ),
        ],
      ),
    );
  }

  /// Link picker: a course, a screen, a teacher, or paste any https link.
  Future<String?> _pickLink() async {
    final kind = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text(_t('hb_link_opens')), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'course'), child: Text(_t('hb_l_course'))),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'teacher'), child: Text(_t('hb_l_teacher'))),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'screen'), child: Text(_t('hb_l_screen'))),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'none'), child: Text(_t('hb_l_none'))),
      ]),
    );
    if (kind == null) return null;
    if (kind == 'none') return '';
    if (kind == 'course') {
      final ids = await _pickCourses(const []);
      return (ids == null || ids.isEmpty) ? null : 'course:${ids.last}';
    }
    if (kind == 'teacher') {
      final n = await _pickTeacher();
      return n == null ? null : 'teacher:$n';
    }
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text(_t('hb_pick_screen')), children: [
        for (final e in _screens.entries)
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'screen:${e.key}'), child: Text(_t(e.value))),
      ]),
    );
  }

  Future<bool?> _edit(Map<String, dynamic> b) {
    final type = '${b['type']}';
    final title = TextEditingController(text: '${b['title'] ?? ''}');
    final at = TextEditingController(text: '${b['at'] ?? 1}');
    final rows = TextEditingController(text: '${b['rows'] ?? 6}');
    final image = TextEditingController(text: '${b['image'] ?? ''}');
    final link = TextEditingController(text: '${b['link'] ?? ''}');
    final body = TextEditingController(text: '${b['body'] ?? ''}');
    final cat = TextEditingController(text: '${b['category'] ?? ''}');
    final tiles = TextEditingController(text: _tilesToText(b));
    final teacher = TextEditingController(text: '${b['teacher'] ?? ''}');
    var ids = [for (final x in (b['course_ids'] as List? ?? const [])) '$x'];
    var style = '${b['style'] ?? 'row'}';
    var source = '${b['source'] ?? 'latest'}';
    Widget f(TextEditingController c, String label,
            {int lines = 1, TextInputType? kb}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
              controller: c,
              maxLines: lines,
              keyboardType: kb,
              decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
        );
    return showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(_nm(_typeNames, type)),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              f(title, _t('hb_f_title')),
              f(at, _t('hb_f_at'),
                  kb: TextInputType.number),
              if (type == 'banner') ...[
                f(image, _t('hb_f_image')),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final u = await _pickImage();
                      if (u != null) setD(() => image.text = u);
                    },
                    child: Text(_t('hb_upload_device')),
                  ),
                ),
                f(body, _t('hb_f_subtitle'), lines: 2),
                f(link, _t('hb_f_link')),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final l = await _pickLink();
                      if (l != null) setD(() => link.text = l);
                    },
                    child: Text(_t('hb_pick_link')),
                  ),
                ),
              ],
              if (type == 'picked')
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final r = await _pickCourses(ids);
                      if (r != null) setD(() => ids = r);
                    },
                    child: Text(_t('hb_picked_n', {'n': '${ids.length}'})),
                  ),
                ),
              if (type == 'teacher') ...[
                f(teacher, _t('hb_f_teacher')),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final n = await _pickTeacher();
                      if (n != null) setD(() => teacher.text = n);
                    },
                    child: Text(_t('hb_pick_teacher_list')),
                  ),
                ),
                f(body, _t('hb_f_bio'), lines: 2),
              ],
              if (type == 'text') f(body, _t('hb_f_text'), lines: 4),
              if (type == 'courses' || type == 'categories' || type == 'numbered' || type == 'picked')
                f(rows, _t('hb_f_count'), kb: TextInputType.number),
              if (type == 'courses' || type == 'numbered') ...[
                DropdownButtonFormField<String>(
                  initialValue: source,
                  decoration: InputDecoration(labelText: _t('hb_f_source')),
                  items: [
                    for (final e in _sourceNames.entries)
                      DropdownMenuItem(value: e.key, child: Text(_t(e.value))),
                  ],
                  onChanged: (v) => setD(() => source = v ?? 'latest'),
                ),
                if (source == 'category')
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Autocomplete<String>(
                      initialValue: TextEditingValue(text: cat.text),
                      optionsBuilder: (v) => AutoCategory.allNames()
                          .where((n) => n.contains(v.text)),
                      onSelected: (v) => cat.text = v,
                      fieldViewBuilder: (c, ctrl, fn, _) {
                        ctrl.addListener(() => cat.text = ctrl.text);
                        return TextField(
                            controller: ctrl,
                            focusNode: fn,
                            decoration: InputDecoration(
                                labelText: _t('hb_f_catname'), border: const OutlineInputBorder()));
                      },
                    ),
                  ),
                if (type == 'courses') DropdownButtonFormField<String>(
                  initialValue: style,
                  decoration: InputDecoration(labelText: _t('hb_f_style')),
                  items: [
                    for (final e in _styleNames.entries)
                      DropdownMenuItem(value: e.key, child: Text(_t(e.value))),
                  ],
                  onChanged: (v) => setD(() => style = v ?? 'row'),
                ),
              ],
              if (type == 'tiles')
                f(tiles,
                    _t('hb_tiles_help'),
                    lines: 6),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(_t('cancel'))),
            FilledButton(
              onPressed: () {
                b['title'] = title.text.trim();
                b['at'] = int.tryParse(at.text.trim()) ?? 1;
                b['rows'] = int.tryParse(rows.text.trim()) ?? 6;
                b['image'] = image.text.trim();
                b['link'] = link.text.trim();
                b['body'] = body.text.trim();
                b['category'] = cat.text.trim();
                b['teacher'] = teacher.text.trim();
                b['course_ids'] = ids;
                b['style'] = style;
                b['source'] = source;
                if (type == 'tiles') {
                  b['items'] = [
                    for (final line in tiles.text.split('\n'))
                      if (line.trim().isNotEmpty)
                        {
                          'icon': line.split('|').first.trim(),
                          'label': line.split('|').length > 1 ? line.split('|')[1].trim() : '',
                          'link': line.split('|').length > 2 ? line.split('|')[2].trim() : '',
                        },
                  ];
                }
                Navigator.pop(ctx, true);
              },
              child: Text(_t('hb_save')),
            ),
          ],
        ),
      ),
    );
  }

  String _t(String k, [Map<String, String>? a]) {
    var v = S.of(context).t(k).replaceAll('{nl}', '\n');
    a?.forEach((x, y) => v = v.replaceAll('{$x}', y));
    return v;
  }

  String _nm(Map<String, String> m, Object? k) {
    final key = m['$k'];
    return key == null ? '$k' : _t(key);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_t('hb_title')), actions: [
        TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(_t('hb_save_publish'))),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(_t('hb_new')),
      ),
      body: _blocks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                    _t('hb_empty'),
                    textAlign: TextAlign.center),
              ),
            )
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 100),
              itemCount: _blocks.length,
              // onReorderItem already adjusts newIndex for the removed item.
              onReorderItem: (a, b) => setState(() {
                _blocks.insert(b, _blocks.removeAt(a));
              }),
              itemBuilder: (_, i) {
                final b = _blocks[i];
                return Card(
                  key: ValueKey(b['id']),
                  child: ListTile(
                    title: Text('${b['title']}'.isEmpty ? _t('hb_untitled') : '${b['title']}'),
                    subtitle: Text('${_nm(_typeNames, b['type'])}  •  ${_t('hb_at_n', {'n': '${b['at']}'})}'),
                    leading: Switch(
                      value: b['enabled'] != false,
                      onChanged: (v) => setState(() => b['enabled'] = v),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _blocks.removeAt(i)),
                    ),
                    onTap: () async {
                      await _edit(b);
                      if (mounted) setState(() {});
                    },
                  ),
                );
              },
            ),
    );
  }
}
