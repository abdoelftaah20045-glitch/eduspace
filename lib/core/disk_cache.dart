import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'tenant.dart';

/// The last copy of a list a screen loaded, kept on the device, so a cold
/// start shows something straight away: before the network answers, and when
/// there is no internet at all. One copy per signed-in user and organization,
/// so a second account never sees the first one's rows.
class DiskCache {
  DiskCache._();

  /// Rows kept per list: enough for the whole course list, small enough to
  /// write quickly.
  static const int maxRows = 400;

  static String get _scope =>
      '${Supabase.instance.client.auth.currentUser?.id ?? ''}|${TenantContext.id}';

  static String _key(String name) => 'disk1_${_scope}_$name';

  static Future<void> save(String name, List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    try {
      final cut = rows.length > maxRows ? rows.sublist(0, maxRows) : rows;
      final p = await SharedPreferences.getInstance();
      await p.setString(_key(name), jsonEncode(cut));
    } catch (_) {
      // A row we cannot encode is not worth an error: the screen just loads
      // from the network as before.
    }
  }

  static Future<List<Map<String, dynamic>>> load(String name) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key(name));
      if (raw == null) return const [];
      final l = jsonDecode(raw);
      if (l is! List) return const [];
      return [
        for (final e in l)
          if (e is Map) Map<String, dynamic>.from(e)
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> remove(String name) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key(name));
    } catch (_) {}
  }

  /// Signing out drops the copies saved for that user.
  static Future<void> clear() async {
    try {
      final p = await SharedPreferences.getInstance();
      final pre = 'disk1_${_scope}_';
      for (final k in p.getKeys().where((k) => k.startsWith(pre)).toList()) {
        await p.remove(k);
      }
    } catch (_) {}
  }
}
