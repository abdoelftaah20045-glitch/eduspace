import 'package:supabase_flutter/supabase_flutter.dart';

import 'disk_cache.dart';
import 'scoped_cache.dart';

/// The signed-in user's own profile row, fetched once and shared by the
/// auth gate, Home header and Profile page (kept 2 minutes, dropped after
/// an edit).
class ProfileCache {
  ProfileCache._();

  static Map<String, dynamic>? _row;
  static String? _uid;
  static DateTime _at = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<Map<String, dynamic>?>? _busy;

  static void clear() {
    _row = null;
    // The saved copy goes too, so an edited name or new avatar is not undone
    // on the next cold start.
    DiskCache.remove('profile');
  }

  /// The last profile row known, without waiting for anything: the header and
  /// the profile page use it on a cold start. Only for the account that loaded
  /// it: after a sign-out on a shared phone the next person must not see the
  /// previous profile (name, photo, phone) in the header.
  static Map<String, dynamic>? get cached {
    _hook();
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null || _uid != uid) return null;
    return _row;
  }

  static bool _hooked = false;

  /// Drops the row on sign-out and when the user changes, the same way the
  /// list caches do.
  static void _hook() {
    if (_hooked) return;
    _hooked = true;
    ScopedCache.onClear(clear);
  }

  /// Fills the memory cache from the copy saved on the device, so the name and
  /// avatar are on screen before the network answers.
  static Future<void> prime() async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null || _row != null) return;
      final rows = await DiskCache.load('profile');
      if (rows.isEmpty) return;
      if (Supabase.instance.client.auth.currentUser?.id != uid) return;
      _row = rows.first;
      _uid = uid;
      // Deliberately left stale so the live row still replaces it.
      _at = DateTime.fromMillisecondsSinceEpoch(0);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> get() {
    final c = Supabase.instance.client;
    final uid = c.auth.currentUser?.id;
    if (uid == null) return Future.value(null);
    if (_row != null &&
        _uid == uid &&
        DateTime.now().difference(_at).inSeconds < 120) {
      return Future.value(_row);
    }
    if (_busy != null) return _busy!;
    final f = _fetch(uid);
    _busy = f;
    f.whenComplete(() {
      if (identical(_busy, f)) _busy = null;
    });
    return f;
  }

  static Future<Map<String, dynamic>?> _fetch(String uid) async {
    final c = Supabase.instance.client;
    Map<String, dynamic>? r;
    try {
      r = await c
          .from('profiles')
          .select(
              'full_name, email, avatar_url, bio, institution, interests, status, status_reason, locale, theme')
          .eq('id', uid)
          .maybeSingle();
    } catch (_) {
      r = await c
          .from('profiles')
          .select(
              'full_name, email, avatar_url, bio, institution, status, status_reason, locale, theme')
          .eq('id', uid)
          .maybeSingle();
    }
    if (r != null) {
      _row = Map<String, dynamic>.from(r);
      _uid = uid;
      _at = DateTime.now();
      DiskCache.save('profile', [_row!]);
    }
    return r;
  }
}
