import 'package:flutter/material.dart';

import '../../core/daily_fact.dart';
import '../../core/l10n.dart';
import '../../core/tenant_settings_cache.dart';
import 'data/admin_tools_repo.dart';

/// Admin: the Home "fact of the day" list. Add, edit, reorder, delete, and show
/// or hide the block. Everything is kept in tenant_settings, so this needs no
/// database change.
class AdminFactsScreen extends StatefulWidget {
  const AdminFactsScreen({super.key});

  @override
  State<AdminFactsScreen> createState() => _AdminFactsScreenState();
}

class _AdminFactsScreenState extends State<AdminFactsScreen> {
  List<DailyFact> _items = [];
  bool _visible = true;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await TenantSettingsCache.value(DailyFacts.key);
      final r = await DailyFacts.load();
      if (!mounted) return;
      setState(() {
        _items = [...r.items];
        // A list that was never saved yet starts switched on, so the first fact
        // an admin adds is visible without a second tap.
        _visible = raw is Map ? raw['visible'] != false : true;
      });
    } catch (_) {
      // Show an empty, usable list instead of a spinner that never stops.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _persist() async {
    final s = S.of(context);
    try {
      await AdminToolsRepository.saveSetting(DailyFacts.key, {
        'visible': _visible,
        'items': [for (final f in _items) f.toJson()],
      });
      TenantSettingsCache.forget();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('saved'))));
      }
    } catch (_) {
      // Never let a failed save look like a saved one.
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
      }
    }
  }

  Future<void> _edit(int? index) async {
    final s = S.of(context);
    final cur = index == null ? const <String, String>{} : _items[index].texts;
    final ctl = {
      for (final l in DailyFact.langs)
        l: TextEditingController(text: (cur[l] ?? '').toString()),
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(s.t('facts_need_ar'),
                  style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: 12),
              for (final l in DailyFact.langs) ...[
                TextField(
                    controller: ctl[l],
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                        labelText: '${s.t('home_fact_label')} (${l.toUpperCase()})')),
                const SizedBox(height: 12),
              ],
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('save'))),
        ],
      ),
    );
    // Read the boxes before disposing them: a disposed controller cannot be
    // read.
    final typed = {
      for (final l in DailyFact.langs) l: ctl[l]!.text.trim(),
    };
    for (final c in ctl.values) {
      c.dispose();
    }
    if (ok != true) return;
    final fact = DailyFact({
      for (final l in DailyFact.langs)
        if (typed[l]!.isNotEmpty) l: typed[l]!,
    });
    if (fact.isEmpty) return;
    setState(() {
      if (index == null) {
        _items.add(fact);
      } else {
        _items[index] = fact;
      }
    });
    await _persist();
  }

  Future<void> _delete(int index) async {
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text('${s.t('delete')}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('delete'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _items.removeAt(index));
    await _persist();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('admin_sub_facts'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              SwitchListTile(
                value: _visible,
                title: Text(s.t('facts_visible')),
                onChanged: (v) async {
                  setState(() => _visible = v);
                  await _persist();
                },
              ),
              const Divider(height: 1),
              Expanded(
                child: _items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(s.t('facts_empty'),
                              textAlign: TextAlign.center),
                        ),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
                        itemCount: _items.length,
                        // onReorderItem already adjusts newIndex for the
                        // removed item.
                        onReorderItem: (oldI, newI) async {
                          setState(() {
                            final f = _items.removeAt(oldI);
                            _items.insert(newI, f);
                          });
                          await _persist();
                        },
                        itemBuilder: (ctx, i) {
                          final f = _items[i];
                          return Card(
                            key: ValueKey(f),
                            child: ListTile(
                              leading: const Icon(Icons.drag_handle),
                              title: Text(f.forLanguage('ar'),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                  '${i + 1}/${_items.length}  •  '
                                  '${f.toJson().keys.join(', ').toUpperCase()}',
                                  style: Theme.of(ctx).textTheme.bodySmall),
                              onTap: () => _edit(i),
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _delete(i),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(null),
        icon: const Icon(Icons.add),
        label: Text(s.t('add')),
      ),
    );
  }
}
