import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/disk_cache.dart';
import '../../../core/search_norm.dart';
import '../../../core/tenant.dart';

class LibraryItem {
  LibraryItem({
    required this.id,
    required this.title,
    this.description = '',
    required this.fileUrl,
    this.fileType = 'pdf',
    this.category = 'general',
    this.sizeBytes,
    this.courseId,
    this.courseTitle,
    this.downloads = 0,
    this.author = '',
    this.coverUrl,
    this.kind = 'file',
    this.license = '',
    this.source = '',
    this.language = '',
    required this.createdAt,
  });

  final String id;
  final String title;
  final String description;
  final String fileUrl;
  final String fileType;
  final String category;
  final int? sizeBytes;
  final String? courseId;
  final String? courseTitle;
  final int downloads;
  final String author;
  final String? coverUrl;
  final String kind;
  final String license;
  final String source;
  final String language;
  final DateTime createdAt;

  factory LibraryItem.fromMap(Map<String, dynamic> m) {
    final course = m['courses'];
    return LibraryItem(
      id: m['id'] as String,
      title: (m['title'] as String?) ?? '',
      description: (m['description'] as String?) ?? '',
      fileUrl: (m['file_url'] as String?) ?? '',
      fileType: (m['file_type'] as String?) ?? 'pdf',
      category: (m['category'] as String?) ?? 'general',
      sizeBytes: (m['size_bytes'] as num?)?.toInt(),
      courseId: m['course_id'] as String?,
      courseTitle: course is Map ? course['title'] as String? : null,
      downloads: (m['downloads'] as num?)?.toInt() ?? 0,
      author: (m['author'] as String?) ?? '',
      coverUrl: (m['cover_url'] as String?),
      kind: (m['kind'] as String?) ?? 'file',
      license: (m['license'] as String?) ?? '',
      source: (m['source'] as String?) ?? '',
      language: (m['language'] as String?) ?? '',
      createdAt:
          DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal() ??
              DateTime.now(),
    );
  }
}

class LibraryRepository {
  LibraryRepository._();

  static SupabaseClient get _c => Supabase.instance.client;

  /// Items visible to the user, optionally filtered by search text and
  /// category. Filters before ordering (PostgREST transform builder).
  /// Folders of the library (spec S40). Returns an empty list when the
  /// folders table has not been created yet, so the screen simply shows no
  /// folder row.
  static Future<List<Map<String, dynamic>>> fetchFolders() async {
    try {
      final r = await _c
          .from('library_folders')
          .select('id,name,parent_id,sort_order')
          .eq('tenant_id', TenantContext.id)
          .order('sort_order')
          .order('name');
      return List<Map<String, dynamic>>.from(r as List);
    } catch (_) {
      return const [];
    }
  }

  /// Creates a folder for the current organization. Throws when the folders
  /// table is not set up yet; the caller shows the generic error.
  static Future<void> createFolder(String name, {String? parentId}) async {
    await _c.from('library_folders').insert({
      'name': name.trim(),
      'tenant_id': TenantContext.id,
      if (parentId != null) 'parent_id': parentId,
    });
  }

  /// Renames a folder. RLS limits it to the organization's admins.
  static Future<void> renameFolder(String id, String name) async {
    final done = await _c
        .from('library_folders')
        .update({'name': name.trim()})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('folder not renamed');
  }

  /// Moves a folder under another folder, or to the top level when [parentId]
  /// is null. Refuses to put a folder inside itself or inside one of its own
  /// subfolders, which would cut that branch off the tree.
  static Future<void> moveFolder(String id, String? parentId) async {
    if (parentId != null) {
      final all = await fetchFolders();
      if (folderWithChildren(all, id).contains(parentId)) {
        throw Exception('a folder cannot be moved inside itself');
      }
    }
    final done = await _c
        .from('library_folders')
        .update({'parent_id': parentId})
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('folder not moved');
  }

  /// Deletes a folder. Its subfolders go with it; files inside are kept and
  /// become "no folder" (the database sets their folder to null).
  static Future<void> deleteFolder(String id) async {
    // Same shape as delete(): a refused delete answers success, and the folder
    // screen reloads with the folder still there and no reason given.
    final done = await _c
        .from('library_folders')
        .delete()
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('folder not deleted');
  }

  /// "Parent / Child" label for a folder, so subfolders read clearly in a flat
  /// list. Stops on a missing parent or a loop.
  static String folderLabel(
      List<Map<String, dynamic>> all, Map<String, dynamic> f) {
    final byId = {for (final x in all) '${x['id']}': x};
    final parts = <String>['${f['name']}'];
    var cur = f;
    var guard = 0;
    while (cur['parent_id'] != null && guard++ < 10) {
      final p = byId['${cur['parent_id']}'];
      if (p == null) break;
      parts.insert(0, '${p['name']}');
      cur = p;
    }
    return parts.join(' / ');
  }

  /// The folder id plus every folder below it.
  static Set<String> folderWithChildren(
      List<Map<String, dynamic>> all, String id) {
    final out = <String>{id};
    var added = true;
    while (added) {
      added = false;
      for (final x in all) {
        final p = x['parent_id'];
        if (p != null && out.contains('$p') && out.add('${x['id']}')) {
          added = true;
        }
      }
    }
    return out;
  }

  /// Ids of the items inside one folder.
  static Future<Set<String>> folderItemIds(Object folderId) async {
    try {
      final ids = folderId is Set<String> ? folderId.toList() : [folderId];
      final r = await _c
          .from('library_items')
          .select('id')
          .inFilter('folder_id', ids)
          .limit(2000).timeout(const Duration(seconds: 20));
      return {for (final m in r as List) '${m['id']}'};
    } catch (_) {
      return <String>{};
    }
  }

  static const String _cols =
      'id,title,description,file_url,file_type,category,size_bytes,course_id,'
      'downloads,author,cover_url,kind,license,source,language,created_at,'
      'courses(title)';
  static List<LibraryItem>? _lc;
  static String? _lcScope;
  static DateTime _lcAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<LibraryItem>>? _lcBusy;

  static String get _lscope =>
      '${_c.auth.currentUser?.id}|${TenantContext.id}';

  static void invalidate() {
    _lc = null;
  }

  /// The plain list (no search, no category) is shared by the Library tab,
  /// the Home shelves and the books shelf: one request, kept 2 minutes.
  /// Admin screens pass [fresh] to always read the server.
  static Future<List<LibraryItem>> fetchItems({
    String query = '',
    String? category,
    int limit = 200,
    bool fresh = false,
  }) async {
    final plain = query.trim().isEmpty && (category == null || category.isEmpty);
    if (!plain || fresh) return _fetchItemsRaw(query, category, limit);
    if (_lc != null &&
        _lcScope == _lscope &&
        DateTime.now().difference(_lcAt).inSeconds < 120) {
      return _lc!.length > limit ? _lc!.sublist(0, limit) : _lc!;
    }
    final sc = _lscope;
    final f = _lcBusy ??= _fetchItemsRaw('', null, 150).then((r) {
      _lc = r;
      _lcScope = sc;
      _lcAt = DateTime.now();
      return r;
    }).whenComplete(() => _lcBusy = null);
    final r = await f;
    return r.length > limit ? r.sublist(0, limit) : r;
  }

  static Future<List<LibraryItem>> _fetchItemsRaw(
      String query, String? category, int limit) async {
    var q = _c
        .from('library_items')
        .select(_cols)
        .eq('tenant_id', TenantContext.id);
    final safe = query.replaceAll(',', ' ').replaceAll('(', ' ')
        .replaceAll(')', ' ').trim();
    if (safe.isNotEmpty) {
      // Same search as the whole-app search box: Arabic letter variants
      // (أ إ آ ا, ى ي, ة ه) match each other, words may sit apart, and an
      // Arabic word also finds the English one for a subject.
      final pats = <String>{
        for (final a in crossLangQueries(safe))
          '%${a.replaceAll(RegExp(r'[اهيى]'), '_').replaceAll(' ', '%')}%',
      };
      q = q.or([
        for (final pat in pats) ...['title.ilike.$pat', 'description.ilike.$pat', 'author.ilike.$pat'],
      ].join(','));
    }
    if (category != null && category.isNotEmpty) {
      q = q.eq('category', category);
    }
    final rows = await q
        .order('created_at', ascending: false)
        .limit(limit).timeout(const Duration(seconds: 20));
    // Keep a copy on the device so the shelf opens with books on it before
    // the network answers (and with no internet).
    if (safe.isEmpty && (category == null || category.isEmpty)) {
      DiskCache.save(
          'library', [for (final m in rows) Map<String, dynamic>.from(m)]);
    }
    return rows.map(LibraryItem.fromMap).toList();
  }

  /// The device copy of the shelf: shown at once on a cold start while the
  /// live list is still loading.
  static Future<List<LibraryItem>> savedItems({int limit = 500}) async {
    final rows = await DiskCache.load('library');
    if (rows.isEmpty) return const [];
    final out = <LibraryItem>[];
    for (final m in rows.take(limit)) {
      try {
        out.add(LibraryItem.fromMap(m));
      } catch (_) {}
    }
    return out;
  }

  static Future<Set<String>> fetchCategories() async {
    final rows = await _c
        .from('library_items')
        .select('category')
        .eq('tenant_id', TenantContext.id)
        .limit(500).timeout(const Duration(seconds: 20));
    return rows
        .map((m) => (m['category'] as String?) ?? 'general')
        .where((c) => c.isNotEmpty)
        .toSet();
  }

  static Future<void> bumpDownloads(String id) async {
    // Best-effort counter; ignore errors so opening a file never fails.
    try {
      final row = await _c
          .from('library_items')
          .select('downloads')
          .eq('id', id)
          .single();
      await _c.from('library_items').update({
        'downloads': ((row['downloads'] as num?)?.toInt() ?? 0) + 1,
      }).eq('id', id);
    } catch (_) {}
  }

  /// Upload a resource file to the private resources bucket and return its
  /// `storage://` reference for library_items.file_url.
  static Future<String> uploadResourceFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final safe = fileName.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final path =
        '${TenantContext.id}/uploads/${DateTime.now().millisecondsSinceEpoch}_$safe';
    await _c.storage.from('resources').uploadBinary(path, bytes);
    return 'storage://resources/$path';
  }

  /// Resolve a stored file_url to something openable: private storage
  /// references become short-lived signed URLs, external links pass through.
  static Future<String> resolveUrl(String fileUrl) async {
    if (!fileUrl.startsWith('storage://')) return fileUrl;
    final rest = fileUrl.substring('storage://'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0) return fileUrl;
    final bucket = rest.substring(0, slash);
    final path = rest.substring(slash + 1);
    return _c.storage.from(bucket).createSignedUrl(path, 300);
  }

  static Future<String> create(Map<String, dynamic> values) async {
    invalidate();
    final row = await _c
        .from('library_items')
        .insert({
          ...values,
          'created_by': _c.auth.currentUser?.id,
          'tenant_id': TenantContext.id,
        })
        .select('id')
        .single();
    return row['id'] as String;
  }

  static Future<List<String>> fetchFeatured() async {
    try {
      final st = await _c
          .from('tenant_settings')
          .select('setting_value')
          .eq('tenant_id', TenantContext.id)
          .eq('setting_key', 'books_featured')
          .maybeSingle();
      final v = st?['setting_value'];
      if (v is Map && v['ids'] is List) {
        return (v['ids'] as List).map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const [];
  }

  static Future<void> setFeatured(List<String> ids) async {
    await _c.from('tenant_settings').upsert({
      'tenant_id': TenantContext.id,
      'setting_key': 'books_featured',
      'setting_value': {'ids': ids},
    }, onConflict: 'tenant_id,setting_key');
  }

  static Future<void> delete(String id) async {
    invalidate();
    // A delete the row rules filtered out answers success and removes nothing.
    // The admin screens report the reason only when this throws, so ask for the
    // row back and throw when nothing went.
    final done = await _c
        .from('library_items')
        .delete()
        .eq('id', id)
        .select('id');
    if ((done as List).isEmpty) throw Exception('library item not deleted');
  }
}
