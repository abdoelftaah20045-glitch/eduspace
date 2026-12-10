import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import '../../core/tenant.dart';
import 'data/admin_cache.dart';

/// Admin: instructor profiles and which courses they teach (A12).
/// Needs the instructors table (part64 SQL).
class AdminInstructorsScreen extends StatefulWidget {
  const AdminInstructorsScreen({super.key});

  @override
  State<AdminInstructorsScreen> createState() => _AdminInstructorsScreenState();
}

class _AdminInstructorsScreenState extends State<AdminInstructorsScreen> {
  SupabaseClient get _c => Supabase.instance.client;
  List<Map<String, dynamic>>? _items;
  Map<String, int> _counts = {};
  bool _missing = false;


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final rows = await _c
          .from('instructors')
          .select()
          .eq('tenant_id', TenantContext.id)
          .order('name');
      final cs = await _c
          .from('courses')
          .select('instructor_ref')
          .eq('tenant_id', TenantContext.id)
          .not('instructor_ref', 'is', null)
          .limit(2000);
      final counts = <String, int>{};
      for (final r in cs) {
        final id = r['instructor_ref'] as String;
        counts[id] = (counts[id] ?? 0) + 1;
      }
      if (mounted) {
        setState(() {
          _items = List<Map<String, dynamic>>.from(rows);
          _counts = counts;
          _missing = false;
        });
      }
      AdminCache.save('instructors', [
        for (final r in rows)
          {
            ...Map<String, dynamic>.from(r as Map),
            '_courses': counts['${r['id'] ?? ''}'] ?? 0,
          },
      ]);
    } catch (_) {
      // No signal: the instructors we last loaded still stand, with the course
      // counts they had.
      final saved = await AdminCache.load('instructors');
      final counts = <String, int>{
        for (final m in saved)
          '${m['id'] ?? ''}': (m['_courses'] as num?)?.toInt() ?? 0,
      };
      if (mounted) {
        setState(() {
          _items = saved;
          _counts = counts;
          _missing = saved.isEmpty;
        });
      }
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _edit(Map<String, dynamic>? cur) async {
    final name = TextEditingController(text: '${cur?['name'] ?? ''}');
    final bio = TextEditingController(text: '${cur?['bio'] ?? ''}');
    final photo = TextEditingController(text: '${cur?['photo_url'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                decoration:
                    InputDecoration(labelText: S.of(context).t('tk_name'))),
            const SizedBox(height: 8),
            TextField(
                controller: bio,
                minLines: 1,
                maxLines: 4,
                decoration: InputDecoration(
                    labelText: S.of(context).t('tk_bio'))),
            const SizedBox(height: 8),
            TextField(
                controller: photo,
                decoration: InputDecoration(
                    labelText: S.of(context).t('in_photo'))),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(S.of(context).t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(S.of(context).t('save'))),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final data = {
      'name': name.text.trim(),
      'bio': bio.text.trim(),
      'photo_url': photo.text.trim().isEmpty ? null : photo.text.trim(),
    };
    try {
      if (cur == null) {
        await _c.from('instructors').insert({
          ...data,
          'tenant_id': TenantContext.id,
        });
      } else {
        final saved = await _c
            .from('instructors')
            .update(data)
            .eq('id', cur['id'])
            .select('id');
        if ((saved as List).isEmpty) throw Exception('instructor not saved');
        await _c
            .from('courses')
            .update({
              'instructor_name': data['name'],
              'instructor_photo_url': data['photo_url'],
            })
            .eq('instructor_ref', cur['id']);
      }
      await _load();
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('generic_error'));
    }
  }

  Future<void> _toggle(Map<String, dynamic> i) async {
    try {
      final done = await _c
          .from('instructors')
          .update({'is_active': !(i['is_active'] == true)})
          .eq('id', i['id'])
          .select('id');
      if ((done as List).isEmpty) throw Exception('instructor not updated');
      await _load();
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('generic_error'));
    }
  }

  Future<void> _linkCourses(Map<String, dynamic> i) async {
    List<Map<String, dynamic>> courses;
    try {
      courses = List<Map<String, dynamic>>.from(await _c
          .from('courses')
          .select('id, title, instructor_ref')
          .eq('tenant_id', TenantContext.id)
          .order('title')
          .limit(500));
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('generic_error'));
      return;
    }
    final chosen = <String>{
      for (final c in courses)
        if (c['instructor_ref'] == i['id']) c['id'] as String
    };
    final before = Set<String>.from(chosen);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('${i['name']}'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in courses)
                  CheckboxListTile(
                    dense: true,
                    value: chosen.contains(c['id']),
                    title: Text('${c['title']}',
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    onChanged: (v) => setD(() {
                      if (v == true) {
                        chosen.add(c['id'] as String);
                      } else {
                        chosen.remove(c['id']);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(S.of(context).t('cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(S.of(context).t('save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final add = chosen.difference(before).toList();
      final drop = before.difference(chosen).toList();
      if (add.isNotEmpty) {
        await _c.from('courses').update({
          'instructor_ref': i['id'],
          'instructor_name': i['name'],
          'instructor_photo_url': i['photo_url'],
        }).inFilter('id', add);
      }
      if (drop.isNotEmpty) {
        await _c
            .from('courses')
            .update({'instructor_ref': null}).inFilter('id', drop);
      }
      await _load();
    } catch (_) {
      if (!mounted) return;
      _snack(S.of(context).t('generic_error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('admin_instructors')),
        actions: [
          IconButton(
              onPressed: _missing ? null : () => _edit(null),
              icon: const Icon(Icons.add)),
        ],
      ),
      body: items == null
          ? const SizedBox.shrink()
          : _missing
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(S.of(context).t('in_sql')),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
                    itemCount: items.length,
                    itemBuilder: (context, k) {
                      final i = items[k];
                      final active = i['is_active'] == true;
                      final photo = '${i['photo_url'] ?? ''}';
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundImage:
                                photo.isEmpty ? null : NetworkImage(photo),
                            child: photo.isEmpty
                                ? Text('${i['name']}'.characters.first)
                                : null,
                          ),
                          title: Text('${i['name']}'),
                          subtitle: Text(
                              '${S.of(context).t('in_courses_n').replaceAll('{n}', '${_counts[i['id']] ?? 0}')}'
                              '${active ? '' : S.of(context).t('in_inactive')}'),
                          onTap: () => _edit(i),
                          trailing: PopupMenuButton<String>(
                            onSelected: (v) {
                              if (v == 'link') _linkCourses(i);
                              if (v == 'toggle') _toggle(i);
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                  value: 'link',
                                  child: Text(
                                      S.of(context).t('in_link_courses'))),
                              PopupMenuItem(
                                  value: 'toggle',
                                  child: Text(active
                                      ? S.of(context).t('in_deactivate')
                                      : S.of(context).t('in_activate'))),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
