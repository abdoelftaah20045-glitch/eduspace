import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/l10n.dart';

import '../library/book_links.dart';
import '../library/books_shelf.dart';
import '../library/data/library_repo.dart';
import 'admin_book_sources_screen.dart';
import 'admin_books_review_screen.dart';
import 'file_import_screen.dart' show parseTable;


const kBooksTemplate = 'title,author,category,link,cover_url,language\n'
    'Book title,Author name,Medicine,https://drive.google.com/file/d/FILE_ID/view,,ar\n'
    'Another book,,General,https://archive.org/details/ITEM_ID,,en\n';

/// Admin: books are only a title + external link (Drive, Archive.org,
/// Dropbox, direct PDF). No file is stored in the app or on the server.
class AdminBooksScreen extends StatefulWidget {
  const AdminBooksScreen({super.key});

  @override
  State<AdminBooksScreen> createState() => _AdminBooksScreenState();
}

class _AdminBooksScreenState extends State<AdminBooksScreen> {
  List<LibraryItem>? _books;
  List<String> _featured = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _warm();
  }

  /// Shows the last saved books straight away, before the network answers.
  Future<void> _warm() async {
    if (_books != null) return;
    final saved = await LibraryRepository.savedItems();
    final books = saved.where((b) => b.kind == 'book').toList();
    if (!mounted || _books != null) return;
    if (books.isNotEmpty) setState(() => _books = books);
  }

  Future<void> _load() async {
    try {
      final all = await LibraryRepository.fetchItems(limit: 500, fresh: true);
      final feat = await LibraryRepository.fetchFeatured();
      if (mounted) {
        setState(() {
          _books = all.where((b) => b.kind == 'book').toList();
          _featured = List<String>.from(feat);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _books ??= const []);
        // Say it failed instead of leaving an empty list that looks like no data.
        _snack(S.of(context).t('bk_load_fail'));
      }
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _addOne() async {
    final title = TextEditingController();
    final author = TextEditingController();
    final cat = TextEditingController();
    final link = TextEditingController();
    final cover = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).t('bk_add')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: title,
                decoration:
                    InputDecoration(labelText: S.of(context).t('bk_title'))),
            TextField(
                controller: author,
                decoration:
                    InputDecoration(labelText: S.of(context).t('bk_author'))),
            TextField(
                controller: cat,
                decoration:
                    InputDecoration(labelText: S.of(context).t('bk_category'))),
            TextField(
                controller: link,
                decoration: InputDecoration(
                    labelText: S.of(context).t('bk_link'))),
            TextField(
                controller: cover,
                decoration: InputDecoration(
                    labelText: S.of(context).t('bk_cover'))),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(S.of(context).t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(S.of(context).t('bk_save'))),
        ],
      ),
    );
    if (ok != true) return;
    if (title.text.trim().isEmpty || link.text.trim().isEmpty) {
      if (!mounted) return;
      _snack(S.of(context).t('bk_required'));
      return;
    }
    await _insert(title.text, author.text, cat.text, link.text, cover.text);
    await _load();
  }

  Future<void> _toggleFeatured(LibraryItem b) async {
    final next = List<String>.from(_featured);
    if (next.contains(b.id)) {
      next.remove(b.id);
    } else {
      next.add(b.id);
    }
    try {
      await LibraryRepository.setFeatured(next);
      if (mounted) setState(() => _featured = next);
    } catch (_) {
      _snack('Error');
    }
  }

  Future<void> _insert(String title, String author, String cat, String link,
      String cover,
      {String language = ''}) async {
    final l = BookLinks.resolve(link, coverOverride: cover);
    await LibraryRepository.create({
      'title': title.trim(),
      'file_url': link.trim(),
      'file_type': 'link',
      'category': cat.trim().isEmpty ? 'general' : cat.trim(),
      'author': author.trim(),
      'cover_url': l.coverUrl,
      'kind': 'book',
      'language': language.isNotEmpty
          ? language
          : (RegExp(r'[\u0600-\u06FF]').hasMatch(title) ? 'ar' : 'en'),
      'source': Uri.tryParse(link.trim())?.host ?? '',
    });
  }

  Future<void> _bulk() async {
    final res = await FilePicker.pickFiles();
    if (res.isEmpty || !mounted) return;
    final f = res.first;
    final bytes = await f.readAsBytes();
    setState(() => _busy = true);
    var added = 0;
    var skipped = 0;
    try {
      final rows = parseTable(f.name, bytes);
      if (rows.isEmpty) {
        if (!mounted) return;
        _snack(S.of(context).t('bk_empty_file'));
        return;
      }
      final head = rows.first.map((e) => e.toLowerCase().trim()).toList();
      int col(List<String> names) {
        for (final n in names) {
          final i = head.indexOf(n);
          if (i >= 0) return i;
        }
        return -1;
      }

      final iT = col(['title', 'name', 'العنوان', 'الاسم']);
      final iA = col(['author', 'المؤلف']);
      final iC = col(['category', 'التصنيف']);
      final iL = col(['link', 'url', 'book_url', 'file_url', 'الرابط']);
      final iV = col(['cover_url', 'cover', 'الغلاف']);
      final iG = col(['language', 'lang', 'اللغة']);
      if (iT < 0 || iL < 0) {
        if (!mounted) return;
        _snack(S.of(context).t('bk_cols'));
        return;
      }
      String cell(List<String> r, int i) =>
          i >= 0 && i < r.length ? r[i].trim() : '';
      final existing = {for (final b in _books ?? const <LibraryItem>[]) b.fileUrl};
      for (final r in rows.skip(1)) {
        final t = cell(r, iT);
        final l = cell(r, iL);
        if (t.isEmpty || !l.startsWith('http') || existing.contains(l)) {
          skipped++;
          continue;
        }
        try {
          var lg = cell(r, iG).toLowerCase();
          if (lg.startsWith('ar') || lg.contains('عرب')) {
            lg = 'ar';
          } else if (lg.startsWith('en') || lg.contains('انجل') || lg.contains('إنجل')) {
            lg = 'en';
          } else {
            lg = '';
          }
          await _insert(t, cell(r, iA), cell(r, iC), l, cell(r, iV), language: lg);
          existing.add(l);
          added++;
        } catch (_) {
          skipped++;
        }
      }
      if (!mounted) return;
      _snack(S.of(context).t('bk_added').replaceAll('{a}', '$added').replaceAll('{s}', '$skipped'));
    } catch (e) {
      if (!mounted) return;
      _snack(S.of(context).t('bk_read_fail'));
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<void> _delete(LibraryItem b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).t('bk_del_q')),
        content: Text(b.title),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(S.of(context).t('cancel'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(S.of(context).t('delete'))),
        ],
      ),
    );
    if (ok == true) {
      try {
        await LibraryRepository.delete(b.id);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(S.of(context).t('generic_error'))));
        }
      }
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = _books;
    return Scaffold(
      appBar: AppBar(
        title: Text(S.of(context).t('bk_manage')),
        actions: [
          IconButton(
            tooltip: S.of(context).t('bk_review'),
            icon: const Icon(Icons.fact_check_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AdminBooksReviewScreen())).then((_) => _load()),
          ),
          IconButton(
            tooltip: S.of(context).t('bk_sources'),
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const AdminBookSourcesScreen())),
          ),
          IconButton(
            tooltip: S.of(context).t('bk_import'),
            icon: const Icon(Icons.upload_file),
            onPressed: _busy ? null : _bulk,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addOne,
        icon: const Icon(Icons.add),
        label: Text(S.of(context).t('bk_new')),
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const AdminBooksReviewScreen())).then((_) => _load()),
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(S.of(context).t('bk_review_full')),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Row(children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy ? null : _bulk,
                  icon: const Icon(Icons.upload_file),
                  label: Text(S.of(context).t('bk_import')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AdminBookSourcesScreen())),
                  icon: const Icon(Icons.search),
                  label: Text(S.of(context).t('bk_sources')),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
            child: Text(
              S.of(context).t('bk_note'),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          Expanded(
            child: books == null
                ? const Center(child: CircularProgressIndicator())
                : books.isEmpty
                    ? Center(child: Text(S.of(context).t('bk_none')))
                    : RefreshIndicator(onRefresh: _load, child: ListView.builder(
                        itemCount: books.length,
                        itemBuilder: (c, i) {
                          final b = books[i];
                          return ListTile(
                            leading: SizedBox(
                                width: 40, height: 56, child: BookCover(item: b)),
                            title: Text(b.title,
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            subtitle: Text(
                                [b.author, b.category]
                                    .where((x) => x.isNotEmpty)
                                    .join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: S.of(context).t('bk_feature'),
                                  icon: Icon(_featured.contains(b.id)
                                      ? Icons.star
                                      : Icons.star_border),
                                  onPressed: () => _toggleFeatured(b),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () => _delete(b),
                                ),
                              ],
                            ),
                            onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => BookReaderScreen(item: b))),
                          );
                        },
                      )),
          ),
        ],
      ),
    );
  }
}
