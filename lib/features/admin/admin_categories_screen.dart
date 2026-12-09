import '../../core/scoped_cache.dart';
import '../../core/admin_search.dart';
import '../../core/search_norm.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/tenant.dart';

import '../../core/l10n.dart';
import 'data/admin_cache.dart';
import 'data/admin_tools_repo.dart';

/// Categories, levels and tags (A11).
class AdminCategoriesScreen extends StatefulWidget {
  const AdminCategoriesScreen({super.key});

  @override
  State<AdminCategoriesScreen> createState() => _AdminCategoriesScreenState();
}

class _AdminCategoriesScreenState extends State<AdminCategoriesScreen> {
  static final _cache = ScopedCache<List<Map<String, dynamic>>>();
  List<Map<String, dynamic>>? _items = _cache.get();
  String _q = '';
  bool _failed = false;

  static const _kinds = ['category', 'level', 'tag'];

  @override
  void initState() {
    super.initState();
    _warm();
    if (!_cache.fresh(const Duration(minutes: 2))) _load();
  }

  /// Shows the last saved categories straight away, before the network answers.
  Future<void> _warm() async {
    if (_items != null) return;
    final saved = await AdminCache.load('categories');
    if (!mounted || _items != null) return;
    if (saved.isNotEmpty) setState(() => _items = saved);
  }

  Future<void> _load() async {
    try {
      final items = await AdminToolsRepository.fetchCategories();
      _cache.set(items);
      AdminCache.save('categories', items);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      // Keep showing the saved copy rather than an error screen.
      if (mounted) setState(() => _failed = _items == null);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      await _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).t('generic_error'))));
    }
  }

  Future<String?> _askName(String title, {String initial = ''}) {
    final s = S.of(context);
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(labelText: s.t('item_name')),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: Text(s.t('save'))),
        ],
      ),
    );
  }

  Future<void> _add(String kind) async {
    final name = await _askName(S.of(context).t('kind_$kind'));
    if (name == null || name.isEmpty) return;
    await _run(() => AdminToolsRepository.addCategory(kind, name));
  }

  Future<void> _rename(Map<String, dynamic> item) async {
    final name = await _askName(S.of(context).t('rename'),
        initial: item['name'] as String);
    if (name == null || name.isEmpty) return;
    await _run(
        () => AdminToolsRepository.renameCategory(item['id'] as String, name));
  }

  Future<void> _setImage(Map<String, dynamic> item) async {
    final name = item['name'] as String;
    final c = Supabase.instance.client;
    Map<String, dynamic> map = {};
    try {
      final r = await c
          .from('tenant_settings')
          .select('setting_value')
          .eq('tenant_id', TenantContext.id)
          .eq('setting_key', 'category_images')
          .maybeSingle();
      final v = r?['setting_value'];
      if (v is Map) map = Map<String, dynamic>.from(v);
    } catch (_) {}
    if (!mounted) return;
    final ctl = TextEditingController(text: '${map[name] ?? ''}');
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).t('ct_image_title').replaceAll('{n}', name)),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
              labelText: S.of(context).t('ct_image_hint')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.of(context).t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(S.of(context).t('save'))),
        ],
      ),
    );
    if (url == null) return;
    if (url.isEmpty) {
      map.remove(name);
    } else {
      map[name] = url;
    }
    await _run(() async {
      await c.from('tenant_settings').upsert({
        'tenant_id': TenantContext.id,
        'setting_key': 'category_images',
        'setting_value': map,
      }, onConflict: 'tenant_id,setting_key');
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final items = _items;
    return DefaultTabController(
      length: _kinds.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s.t('categories_label')),
          actions: [
            TextButton(
              onPressed: () async {
                final r = await AdminToolsRepository.autoClassifyCourses()
                    .then<(int, int)?>((v) => v)
                    .catchError((_) => null);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(r == null
                        ? s.t('generic_error')
                        : '${s.t('auto_classify_done')} ${r.$1} · ${s.t('auto_classify_left')} ${r.$2}')));
                _load();
              },
              child: Text(s.t('auto_classify')),
            ),
          ],
          bottom: TabBar(
            tabs: [for (final k in _kinds) Tab(text: s.t('kind_$k'))],
          ),
        ),
        body: items == null
            ? (_failed
                ? Center(child: Text(s.t('generic_error')))
                : const Center(child: CircularProgressIndicator()))
            : TabBarView(
                    children: [
                      for (final kind in _kinds)
                        _list(s, items.where((i) => i['kind'] == kind).toList(),
                            kind),
                    ],
                  ),
      ),
    );
  }

  Widget _list(S s, List<Map<String, dynamic>> allRows, String kind) {
    final rows = allRows
        .where((r) => matchesSearch(_q, [r['name'] as String?]))
        .toList();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(kind),
        icon: const Icon(Icons.add),
        label: Text(s.t('add_item')),
      ),
      body: Column(children: [
        AdminSearchField(onChanged: (v) => setState(() => _q = v)),
        Expanded(
          child: rows.isEmpty
          ? Center(child: Text(s.t('no_items')))
          : RefreshIndicator(onRefresh: _load, child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 90),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final item = rows[i];
                return Card(
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  child: ListTile(
                    title: Text(item['name'] as String),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: S.of(context).t('ct_image_tip'),
                          icon: const Icon(Icons.image_outlined),
                          onPressed: () => _setImage(item),
                        ),
                        IconButton(
                          tooltip: s.t('rename'),
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _rename(item),
                        ),
                        IconButton(
                          tooltip: s.t('delete_label'),
                          icon: const Icon(Icons.delete_outline,
                              color: Color(0xFFE53935)),
                          onPressed: () => _run(() =>
                              AdminToolsRepository.deleteCategory(
                                  item['id'] as String)),
                        ),
                      ],
                    ),
                  ),
                );
              },
            )),
        ),
      ]),
    );
  }
}
