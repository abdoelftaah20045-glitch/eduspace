import 'package:supabase_flutter/supabase_flutter.dart';

import 'disk_cache.dart';
import 'tenant.dart';

/// One shared request for every tenant setting the app reads at open
/// (texts, layout, maintenance, paid courses, screen protection...).
/// Callers share the in-flight request and the result for a short time.
class TenantSettingsCache {
  TenantSettingsCache._();

  static const keys = [
    'ui_texts', 'ui_layout', 'ui_faq', 'ui_look', 'ui_limits', 'ui_events',
    'ui_home', 'ui_splash', 'ui_onboarding', 'branding', 'maintenance',
    'paid_courses', 'screen_protection', 'category_images', 'profile_required',
    'home_facts',
  ];

  static List<Map<String, dynamic>>? _rows;
  static String? _scope;
  static DateTime _at = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<List<Map<String, dynamic>>>? _busy;

  static String get _sc =>
      '${Supabase.instance.client.auth.currentUser?.id}|${TenantContext.id}';

  static Future<List<Map<String, dynamic>>> rows({int maxAge = 60}) {
    if (_rows != null &&
        _scope == _sc &&
        DateTime.now().difference(_at).inSeconds < maxAge) {
      return Future.value(_rows!);
    }
    if (_busy != null) return _busy!;
    final f = _fetch();
    _busy = f;
    f.whenComplete(() {
      if (identical(_busy, f)) _busy = null;
    });
    return f;
  }

  /// Reads the settings, and keeps the last answer on the phone so a cold
  /// start with no signal still has the texts, FAQ, events and layout an admin
  /// saved.
  static Future<List<Map<String, dynamic>>> _fetch() async {
    final sc = _sc;
    try {
      final r = await Supabase.instance.client
          .from('tenant_settings')
          .select('setting_key, setting_value')
          .eq('tenant_id', TenantContext.id)
          .inFilter('setting_key', keys);
      final l = [for (final m in r as List) Map<String, dynamic>.from(m as Map)];
      _rows = l;
      _scope = sc;
      _at = DateTime.now();
      DiskCache.save('tenant_settings', l);
      return l;
    } catch (_) {
      final saved = await DiskCache.load('tenant_settings');
      if (saved.isNotEmpty) {
        _rows = saved;
        _scope = sc;
        _at = DateTime.now();
      }
      return saved;
    }
  }

  /// Drops the cached copy, so the next read goes to the database. Called after
  /// an admin saves, so the change shows without waiting for the minute to pass.
  static void forget() {
    _rows = null;
    _at = DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// The value of one setting (null when unset).
  static Future<dynamic> value(String key, {int maxAge = 60}) async {
    final r = await rows(maxAge: maxAge);
    for (final m in r) {
      if (m['setting_key'] == key) return m['setting_value'];
    }
    return null;
  }
}
