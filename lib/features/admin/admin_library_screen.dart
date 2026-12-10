import '../../core/upload_limit.dart';
import '../../core/admin_search.dart';
import '../../core/search_norm.dart';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../tenancy/limit_messages.dart';
import '../library/data/library_repo.dart';
import 'admin_books_screen.dart';
import 'admin_library_folders_screen.dart';
import 'data/admin_repo.dart';

const _fileTypes = [
  'pdf',
  'word',
  'powerpoint',
  'excel',
  'image',
  'video',
  'audio',
  'zip',
  'link',
  'other',
];

/// Admin: add/delete library items.
class AdminLibraryScreen extends StatefulWidget {
  const AdminLibraryScreen({super.key});

  @override
  State<AdminLibraryScreen> createState() => _AdminLibraryScreenState();
}

class _AdminLibraryScreenState extends State<AdminLibraryScreen> {
  List<LibraryItem>? _items;
  String _q = '';
  List<LibraryItem> get _shown => (_items ?? const <LibraryItem>[])
      .where((a) => matchesSearch(_q, [a.title, a.category, a.courseTitle]))
      .toList();

  @override
  void initState() {
    super.initState();
    _load();
    _warm();
  }

  /// Shows the last saved list straight away, before the network answers.
  Future<void> _warm() async {
    if (_items != null) return;
    final saved = await LibraryRepository.savedItems();
    if (!mounted || _items != null) return;
    if (saved.isNotEmpty) setState(() => _items = saved);
  }

  Future<void> _load() async {
    try {
      final items = await LibraryRepository.fetchItems(fresh: true);
      if (mounted) setState(() => _items = items);
    } catch (_) {
      if (mounted) {
        setState(() => _items ??= const []);
        // Say it failed instead of leaving an empty list that looks like no data.
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(S.of(context).t('generic_error'))));
      }
    }
  }

  Future<void> _add() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _LibrarySheet(),
    );
    if (saved == true) await _load();
  }

  Future<void> _delete(LibraryItem item) async {
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(s.t('delete_item')),
        content: Text(s.t('delete_item_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(s.t('delete_action')),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        await LibraryRepository.delete(item.id);
        await _load();
      } catch (e) {
        // A refused delete used to look exactly like a successful one: the list
        // reloaded unchanged and said nothing. Name the reason instead.
        if (!mounted) return;
        final t = '$e';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(t.length > 160 ? t.substring(0, 160) : t),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('library_label')), actions: [
        IconButton(
          tooltip: s.t('lib_folders'),
          icon: const Icon(Icons.folder_open),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const AdminLibraryFoldersScreen())),
        ),
        IconButton(
          tooltip: s.t('books_label'),
          icon: const Icon(Icons.menu_book_rounded),
          onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AdminBooksScreen())),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(s.t('add_file')),
      ),
      body: Column(children: [
        AdminSearchField(onChanged: (v) => setState(() => _q = v)),
        Expanded(child: RefreshIndicator(
        onRefresh: _load,
        child: _items == null
            ? const Center(child: CircularProgressIndicator())
            : _shown.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(32),
                    children: [
                      const SizedBox(height: 80),
                      Center(child: Text(s.t('no_library_items'))),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 96),
                    itemCount: _shown.length,
                    itemBuilder: (context, i) {
                      final item = _shown[i];
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: const Icon(Icons.folder_outlined),
                          title: Text(item.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${s.t('file_type_${item.fileType}')} · '
                            '${item.category}'
                            '${item.courseTitle != null ? ' · ${item.courseTitle}' : ''}',
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: s.t('delete_action'),
                            onPressed: () => _delete(item),
                          ),
                        ),
                      );
                    },
                  ),
      )),
      ]),
    );
  }
}

class _LibrarySheet extends StatefulWidget {
  const _LibrarySheet();

  @override
  State<_LibrarySheet> createState() => _LibrarySheetState();
}

class _LibrarySheetState extends State<_LibrarySheet> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _url = TextEditingController();
  final _category = TextEditingController(text: 'general');
  String _fileType = 'pdf';
  String? _courseId;
  String? _folderId;
  List<Map<String, dynamic>> _folders = const [];
  List<Map<String, dynamic>> _courses = const [];
  bool _saving = false;
  String? _fileName;
  Uint8List? _fileBytes;

  static const _extTypes = {
    'pdf': 'pdf',
    'doc': 'word',
    'docx': 'word',
    'ppt': 'powerpoint',
    'pptx': 'powerpoint',
    'xls': 'excel',
    'xlsx': 'excel',
    'png': 'image',
    'jpg': 'image',
    'jpeg': 'image',
    'gif': 'image',
    'webp': 'image',
    'mp4': 'video',
    'mov': 'video',
    'webm': 'video',
    'mp3': 'audio',
    'wav': 'audio',
    'm4a': 'audio',
    'zip': 'zip',
  };

  Future<void> _pickFile() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    if ((await f.length() ?? 0) > UploadLimit.maxBytes) {
      if (mounted) UploadLimit.warn(context);
      return;
    }
    final fBytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() {
      _fileName = f.name;
      _fileBytes = fBytes;
      final ext = (f.extension ?? '').toLowerCase();
      _fileType = _extTypes[ext] ?? 'other';
    });
  }

  @override
  void initState() {
    super.initState();
    _loadFolders();
    AdminRepository.fetchAllCourses().then((rows) {
      if (mounted) setState(() => _courses = rows);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _url.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _loadFolders() async {
    try {
      final f = await LibraryRepository.fetchFolders();
      if (mounted) setState(() => _folders = f);
    } catch (_) {
      // The folder picker just stays empty; the upload reports its own error.
    }
  }

  Future<void> _newFolder() async {
    final s = S.of(context);
    final ctl = TextEditingController();
    String? parent;
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(s.t('lib_new_folder')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: ctl, autofocus: true),
              if (_folders.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: parent,
                  isExpanded: true,
                  decoration:
                      InputDecoration(labelText: s.t('lib_parent_folder')),
                  items: [
                    DropdownMenuItem<String?>(
                        value: null, child: Text(s.t('lib_no_folder'))),
                    for (final f in _folders)
                      DropdownMenuItem<String?>(
                          value: '${f['id']}',
                          child: Text(LibraryRepository.folderLabel(_folders, f),
                              overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setD(() => parent = v),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(s.t('cancel'))),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
                child: Text(s.t('save'))),
          ],
        ),
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await LibraryRepository.createFolder(name, parentId: parent);
      await _loadFolders();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      var fileUrl = _url.text.trim();
      final bytes = _fileBytes;
      final name = _fileName;
      if (bytes != null && name != null) {
        fileUrl = await LibraryRepository.uploadResourceFile(
            fileName: name, bytes: bytes);
      }
      await LibraryRepository.create({
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'file_url': fileUrl,
        'file_type': _fileType,
        'category': _category.text.trim().isEmpty
            ? 'general'
            : _category.text.trim(),
        'course_id': _courseId,
        if (_folderId != null) 'folder_id': _folderId,
        // The organization's storage limit is counted from this column, so a
        // file uploaded here has to carry its size or the limit cannot apply.
        if (bytes != null) 'size_bytes': bytes.length,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(limitOrGeneric(context, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.t('add_file'),
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              TextFormField(
                controller: _title,
                decoration: InputDecoration(labelText: s.t('title_label')),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? s.t('required_field')
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _url,
                keyboardType: TextInputType.url,
                decoration:
                    InputDecoration(labelText: s.t('file_url_label')),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) && _fileBytes == null
                        ? s.t('url_or_file_required')
                        : null,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _pickFile,
                    icon: const Icon(Icons.upload_file, size: 18),
                    label: Text(s.t('attach_file')),
                  ),
                  if (_fileName != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Text(_fileName!,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _fileType,
                decoration:
                    InputDecoration(labelText: s.t('file_type_label')),
                items: _fileTypes
                    .map((t) => DropdownMenuItem(
                        value: t, child: Text(s.t('file_type_$t'))))
                    .toList(),
                onChanged: (v) => setState(() => _fileType = v ?? 'other'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _category,
                decoration:
                    InputDecoration(labelText: s.t('category_label')),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: _folderId,
                decoration: InputDecoration(labelText: s.t('lib_folder')),
                items: [
                  DropdownMenuItem<String?>(
                      value: null, child: Text(s.t('lib_no_folder'))),
                  for (final f in _folders)
                    DropdownMenuItem<String?>(
                        value: '${f['id']}',
                        child: Text(LibraryRepository.folderLabel(_folders, f))),
                ],
                onChanged: (v) => setState(() => _folderId = v),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                    onPressed: _newFolder,
                    child: Text(s.t('lib_new_folder'))),
              ),
              const SizedBox(height: 4),
              DropdownButtonFormField<String?>(
                initialValue: _courseId,
                decoration: InputDecoration(
                    labelText: s.t('linked_course_optional')),
                items: [
                  DropdownMenuItem<String?>(
                      value: null, child: Text(s.t('no_course'))),
                  ..._courses.map((c) => DropdownMenuItem<String?>(
                        value: c['id'] as String,
                        child: Text((c['title'] as String?) ?? '',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      )),
                ],
                onChanged: (v) => setState(() => _courseId = v),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(s.t('save')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
