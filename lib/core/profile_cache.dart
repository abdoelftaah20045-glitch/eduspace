import 'package:supabase_flutter/supabase_flutter.dart';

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
    }
    return r;
  }
}
