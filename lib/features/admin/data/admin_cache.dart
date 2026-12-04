import '../../../core/disk_cache.dart';

/// The last copy of an admin list, kept on the phone.
///
/// An admin opening the app on a cold start, or with no signal, sees the list
/// they last loaded instead of an empty spinner. One copy per signed-in user
/// and organization, and it is dropped on sign-out.
class AdminCache {
  AdminCache._();

  static Future<List<Map<String, dynamic>>> load(String name) =>
      DiskCache.load('admin_$name');

  static Future<void> save(String name, List<Map<String, dynamic>> rows) =>
      DiskCache.save('admin_$name', rows);
}
