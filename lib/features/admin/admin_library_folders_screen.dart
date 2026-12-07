import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../library/data/library_repo.dart';

/// Admin: rename and delete library folders, and add new ones, in one place.
/// Folders used to be creatable only from inside the add-file sheet, and could
/// never be renamed or removed afterwards.
class AdminLibraryFoldersScreen extends StatefulWidget {
  const AdminLibraryFoldersScreen({super.key});

  @override
  State<AdminLibraryFoldersScreen> createState() =>
      _AdminLibraryFoldersScreenState();
}

class _AdminLibraryFoldersScreenState extends State<AdminLibraryFoldersScreen> {
  List<Map<String, dynamic>>? _folders;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final f = await LibraryRepository.fetchFolders();
      if (mounted) {
        setState(() {
          _folders = f;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _folders ??= const [];
          _failed = true;
        });
      }
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  String _err(Object e) {
    final t = '$e';
    return t.length > 160 ? t.substring(0, 160) : t;
  }

  Future<String?> _askName(String title, String initial) async {
    final s = S.of(context);
    final ctl = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(s.t('save'))),
        ],
      ),
    );
    if (name == null || name.isEmpty) return null;
    return name;
  }

  Future<void> _add() async {
    final s = S.of(context);
    final name = await _askName(s.t('lib_new_folder'), '');
    if (name == null) return;
    try {
      await LibraryRepository.createFolder(name);
      await _load();
    } catch (e) {
      _snack(_err(e));
    }
  }

  Future<void> _rename(Map<String, dynamic> f) async {
    final s = S.of(context);
    final name = await _askName(s.t('lib_rename_folder'), '${f['name'] ?? ''}');
    if (name == null || name == f['name']) return;
    try {
      await LibraryRepository.renameFolder('${f['id']}', name);
      await _load();
    } catch (e) {
      _snack(_err(e));
    }
  }

  /// Moves a folder under another one, or back to the top level. The list of
  /// possible parents leaves out the folder itself and everything below it.
  Future<void> _move(Map<String, dynamic> f) async {
    final s = S.of(context);
    final all = _folders ?? const <Map<String, dynamic>>[];
    final blocked = LibraryRepository.folderWithChildren(all, '${f['id']}');
    final options = [
      for (final x in all)
        if (!blocked.contains('${x['id']}')) x
    ];
    final current = f['parent_id'] == null ? null : '${f['parent_id']}';
    var picked = current;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(s.t('lib_move_folder')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.t('lib_parent_folder')),
              DropdownButton<String?>(
                value: picked,
                isExpanded: true,
                items: [
                  DropdownMenuItem<String?>(
                      value: null, child: Text(s.t('lib_top_level'))),
                  for (final x in options)
                    DropdownMenuItem<String?>(
                      value: '${x['id']}',
                      child: Text(LibraryRepository.folderLabel(all, x),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setSt(() => picked = v),
              ),
            ],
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
      ),
    );
    if (go != true || picked == current) return;
    try {
      await LibraryRepository.moveFolder('${f['id']}', picked);
      await _load();
    } catch (e) {
      _snack(_err(e));
    }
  }

  Future<void> _delete(Map<String, dynamic> f) async {
    final s = S.of(context);
    final below = LibraryRepository.folderWithChildren(
            _folders ?? const [], '${f['id']}')
        .length -
        1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('lib_delete_folder')),
        content: Text(
            '${f['name']}\n\n${s.t('lib_delete_folder_note')}${below > 0 ? '\n+ $below' : ''}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(s.t('delete_action'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await LibraryRepository.deleteFolder('${f['id']}');
      await _load();
    } catch (e) {
      _snack(_err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final folders = _folders;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('lib_folders'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(s.t('lib_new_folder')),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: folders == null
            ? const Center(child: CircularProgressIndicator())
            : folders.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      const SizedBox(height: 80),
                      Center(
                          child: Text(_failed
                              ? s.t('generic_error')
                              : s.t('lib_no_folders'))),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 96),
                    itemCount: folders.length,
                    itemBuilder: (context, i) {
                      final f = folders[i];
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: Text(LibraryRepository.folderLabel(folders, f),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.folder_open),
                                tooltip: s.t('lib_move_folder'),
                                onPressed: () => _move(f),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _rename(f),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: s.t('delete_action'),
                                onPressed: () => _delete(f),
                              ),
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
