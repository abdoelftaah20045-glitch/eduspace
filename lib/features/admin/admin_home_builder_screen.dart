import 'package:flutter/material.dart';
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
  'banner': 'بانر (صورة + رابط)',
  'tiles': 'أيقونات سريعة (روابط مخصصة)',
  'courses': 'صف كورسات',
  'categories': 'الأقسام (مع العدد)',
  'text': 'نص / إعلان',
  'picked': 'كورسات مختارة (أنت تختارها)',
  'teacher': 'مدرس مميز (صورة + كورساته)',
  'chips': 'شريط أقسام سريع (فلاتر)',
  'numbered': 'الأفضل اليوم (ترقيم كبير)',
};
const _sourceNames = {
  'latest': 'الأحدث',
  'free': 'المجانية',
  'rated': 'الأعلى تقييمًا',
  'category': 'قسم معيّن',
};
const _styleNames = {'row': 'صف أفقي', 'grid': 'شبكة', 'list': 'قائمة'};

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
            .showSnackBar(const SnackBar(content: Text('تم الحفظ، الصفحة الرئيسية اتحدثت')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر الحفظ: $e')));
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _add() async {
    final type = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('نوع القسم'),
        children: [
          for (final e in _typeNames.entries)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, e.key), child: Text(e.value)),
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
    'courses': 'الكورسات',
    'lives': 'البثوث المباشرة',
    'exams': 'الاختبارات',
    'library': 'المكتبة',
    'qbank': 'بنك الأسئلة',
    'schedule': 'الجدول',
    'certs': 'شهاداتي',
    'support': 'الدعم',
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
            .showSnackBar(SnackBar(content: Text('تعذر رفع الصورة: $e')));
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
            title: Text('اختر الكورسات (${chosen.length})'),
            content: SizedBox(
              width: double.maxFinite,
              height: 420,
              child: Column(children: [
                TextField(
                    decoration: const InputDecoration(labelText: 'بحث'),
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
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, chosen), child: const Text('تم')),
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
        title: const Text('اختر المدرس'),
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
      builder: (ctx) => SimpleDialog(title: const Text('الرابط يفتح إيه؟'), children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'course'), child: const Text('كورس')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'teacher'), child: const Text('مدرس (كورساته)')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'screen'), child: const Text('شاشة في التطبيق')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'none'), child: const Text('بدون رابط')),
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
      builder: (ctx) => SimpleDialog(title: const Text('اختر الشاشة'), children: [
        for (final e in _screens.entries)
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'screen:${e.key}'), child: Text(e.value)),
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
          title: Text(_typeNames[type] ?? type),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              f(title, 'العنوان'),
              f(at, 'مكانه (0 = فوق كل الأقسام، 1 = بعد أول قسم ...)',
                  kb: TextInputType.number),
              if (type == 'banner') ...[
                f(image, 'رابط الصورة (أو ارفع صورة)'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final u = await _pickImage();
                      if (u != null) setD(() => image.text = u);
                    },
                    child: const Text('رفع صورة من الجهاز'),
                  ),
                ),
                f(body, 'نص تحت العنوان (اختياري)', lines: 2),
                f(link, 'الرابط عند الضغط'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final l = await _pickLink();
                      if (l != null) setD(() => link.text = l);
                    },
                    child: const Text('اختيار كورس / مدرس / شاشة'),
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
                    child: Text('الكورسات المختارة: ${ids.length} (اضغط للتعديل)'),
                  ),
                ),
              if (type == 'teacher') ...[
                f(teacher, 'اسم المدرس'),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: OutlinedButton(
                    onPressed: () async {
                      final n = await _pickTeacher();
                      if (n != null) setD(() => teacher.text = n);
                    },
                    child: const Text('اختيار المدرس من القائمة'),
                  ),
                ),
                f(body, 'نبذة قصيرة (اختياري)', lines: 2),
              ],
              if (type == 'text') f(body, 'النص', lines: 4),
              if (type == 'courses' || type == 'categories' || type == 'numbered' || type == 'picked')
                f(rows, 'عدد العناصر', kb: TextInputType.number),
              if (type == 'courses' || type == 'numbered') ...[
                DropdownButtonFormField<String>(
                  initialValue: source,
                  decoration: const InputDecoration(labelText: 'المصدر'),
                  items: [
                    for (final e in _sourceNames.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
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
                            decoration: const InputDecoration(
                                labelText: 'اسم القسم', border: OutlineInputBorder()));
                      },
                    ),
                  ),
                if (type == 'courses') DropdownButtonFormField<String>(
                  initialValue: style,
                  decoration: const InputDecoration(labelText: 'الشكل'),
                  items: [
                    for (final e in _styleNames.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setD(() => style = v ?? 'row'),
                ),
              ],
              if (type == 'tiles')
                f(tiles,
                    'كل أيقونة في سطر: رمز|الاسم|الرابط\nمثال: 📚|كورساتي|screen:courses\nالروابط: screen:courses/lives/exams/library/qbank/schedule/certs/support، course:رقم، أو رابط https',
                    lines: 6),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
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
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('بناء الصفحة الرئيسية'), actions: [
        TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('حفظ ونشر')),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('قسم جديد'),
      ),
      body: _blocks.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                    'مفيش أقسام مخصصة لسه. اضغط "قسم جديد" وضيف بانر أو أيقونات أو صف كورسات أو الأقسام. الأقسام الأصلية بتفضل زي ما هي وتقدر ترتبها من "الواجهة والترتيب".',
                    textAlign: TextAlign.center),
              ),
            )
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 100),
              itemCount: _blocks.length,
              onReorder: (a, b) => setState(() {
                if (b > a) b--;
                _blocks.insert(b, _blocks.removeAt(a));
              }),
              itemBuilder: (_, i) {
                final b = _blocks[i];
                return Card(
                  key: ValueKey(b['id']),
                  child: ListTile(
                    title: Text('${b['title']}'.isEmpty ? '(بدون عنوان)' : '${b['title']}'),
                    subtitle: Text('${_typeNames[b['type']] ?? b['type']}  •  مكانه ${b['at']}'),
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
