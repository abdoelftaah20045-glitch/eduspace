import 'package:supabase_flutter/supabase_flutter.dart';

import 'tenant.dart';

/// Last-loaded list kept in memory for instant reopen. A value is only
/// returned for the same signed-in user and organization that stored it, and
/// every cache is dropped on sign-out or when the user changes.
class ScopedCache<T> {
  ScopedCache() {
    _all.add(this);
    _listen();
  }

  static final List<ScopedCache<dynamic>> _all = [];
  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    try {
      Supabase.instance.client.auth.onAuthStateChange.listen((e) {
        if (e.event == AuthChangeEvent.signedOut ||
            e.event == AuthChangeEvent.signedIn ||
            e.event == AuthChangeEvent.userUpdated) {
          clearAll();
        }
      });
    } catch (_) {
      _listening = false;
    }
  }

  static final List<void Function()> _hooks = [];

  /// Other in-memory caches register here to be dropped on sign-out/user change.
  static void onClear(void Function() f) {
    _hooks.add(f);
    _listen();
  }

  static void clearAll() {
    for (final h in _hooks) {
      h();
    }
    for (final c in _all) {
      c.clear();
    }
  }

  static String _scope() =>
      '${Supabase.instance.client.auth.currentUser?.id ?? ''}|${TenantContext.id}';

  T? _value;
  String? _key;

  T? get() => _key == _scope() ? _value : null;

  void set(T v) {
    _value = v;
    _key = _scope();
  }

  void clear() {
    _value = null;
    _key = null;
  }
}
