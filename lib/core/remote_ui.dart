import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'tenant.dart';
import 'tenant_settings_cache.dart';

/// Admin-controlled UI: text overrides and layout (visibility + order) are
/// stored per organization in tenant_settings (keys ui_texts, ui_layout) and
/// read by every user. Nothing here needs extra SQL.
class RemoteUi {
  RemoteUi._();

  static final ValueNotifier<int> version = ValueNotifier<int>(0);
  static Map<String, Map<String, String>> texts = {};
  static Map<String, Map<String, dynamic>> layout = {};
  static List<Map<String, dynamic>> faq = [];
  static String? primaryHex;
  /// Whole ui_look map: primary, font, text_light, text_dark, bg_light, bg_dark.
  static Map<String, dynamic> look = {};
  static String brandName = '';
  static String welcomeText = '';
  static Map<String, num> limits = {};
  static List<Map<String, dynamic>> events = [];
  static List<Map<String, dynamic>> homeBlocks = [];
  /// True once the admin saved a Home layout (even an empty one).
  static bool homeBlocksSet = false;

  /// Splash settings (ui_splash). Cached on disk so the splash, which runs
  /// before sign-in, can use them on the next launch.
  static Map<String, dynamic> splash = {};

  static Future<File> _splashFile() async => File(
      '${(await getApplicationSupportDirectory()).path}/ui_splash.json');

  static Future<void> loadSplashCache() async {
    try {
      final f = await _splashFile();
      if (f.existsSync()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) splash = Map<String, dynamic>.from(m);
      }
    } catch (_) {}
  }

  static Future<void> saveSplashCache() async {
    try {
      await (await _splashFile()).writeAsString(jsonEncode(splash));
    } catch (_) {}
  }

  /// Onboarding slides (ui_onboarding), cached on disk like the splash because
  /// onboarding runs before sign-in. Shape: {slides:[{icon,image,title:{ar,en},sub:{ar,en}}]}
  static Map<String, dynamic> onboarding = {};

  static Future<File> _onbFile() async => File(
      '${(await getApplicationSupportDirectory()).path}/ui_onboarding.json');

  static Future<void> loadOnboardingCache() async {
    try {
      final f = await _onbFile();
      if (f.existsSync()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) onboarding = Map<String, dynamic>.from(m);
      }
    } catch (_) {}
  }

  static Future<void> saveOnboardingCache() async {
    try {
      await (await _onbFile()).writeAsString(jsonEncode(onboarding));
    } catch (_) {}
  }

  /// Fetches the latest slides (works before sign-in only if the server
  /// allows it); keeps the cached copy on any failure.
  static Future<void> refreshOnboarding() async {
    try {
      final r = await Supabase.instance.client
          .from('tenant_settings')
          .select('setting_value')
          .eq('tenant_id', TenantContext.id)
          .eq('setting_key', 'ui_onboarding')
          .maybeSingle()
          .timeout(const Duration(seconds: 4));
      final v = r?['setting_value'];
      if (v is Map) {
        onboarding = Map<String, dynamic>.from(v);
        await saveOnboardingCache();
      }
    } catch (_) {}
  }

  static Color? hexColor(String? h) {
    final x = h?.replaceAll('#', '').trim();
    if (x == null || x.length != 6) return null;
    final v = int.tryParse(x, radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  /// Admin-set number (ui_limits) or the built-in default.
  static num limit(String key, num def) => limits[key] ?? def;

  /// A list of settings rows, skipping anything that is not a map.
  ///
  /// One malformed item used to throw inside the load loop, and the outer catch
  /// then stopped every setting after it from being applied - a bad FAQ entry
  /// could cost the reader their branding, limits and home blocks for that
  /// session. A row that is not a map is dropped instead.
  static List<Map<String, dynamic>> settingRows(Object? value) {
    final raw = value is List ? value : const [];
    return [
      for (final e in raw)
        if (e is Map) Map<String, dynamic>.from(e)
    ];
  }

  static Color? get primaryColor {
    final h = primaryHex?.replaceAll('#', '').trim();
    if (h == null || h.length != 6) return null;
    final v = int.tryParse(h, radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  /// Reads the tenant settings that drive the UI.
  ///
  /// [maxAge] is how stale a shared answer may be. Screens that only display
  /// the settings pass a few seconds so opening one after another does not
  /// fetch the same rows again; the admin screens that just saved pass 0,
  /// because they are refreshing the thing they wrote.
  /// The organization the statics below were filled from. Settings are per
  /// organization, so switching to one that saved fewer of them must not keep
  /// the previous organization's texts, layout or home blocks on screen.
  static String? _loadedTenant;

  static void _resetForTenant() {
    final t = TenantContext.id;
    if (_loadedTenant == t) return;
    _loadedTenant = t;
    texts = {};
    layout = {};
    faq = [];
    events = [];
    limits = {};
    look = {};
    brandName = '';
    welcomeText = '';
    primaryHex = null;
    homeBlocks = [];
    homeBlocksSet = false;
    version.value++;
  }

  static Future<void> load({int maxAge = 0}) async {
    try {
      final rows = await TenantSettingsCache.rows(maxAge: maxAge);
      // After the answer, not before: a failed fetch must leave the screen as
      // it was instead of wiping it for a connection that will come back.
      _resetForTenant();
      for (final r in rows) {
        final v = r['setting_value'];
        if (v is! Map) continue;
        if (r['setting_key'] == 'ui_faq') {
          faq = settingRows(v['items']);
          version.value++;
          continue;
        }
        if (r['setting_key'] == 'branding') {
          brandName = (v['display_name'] ?? '').toString().trim();
          welcomeText = (v['welcome'] ?? '').toString().trim();
          version.value++;
          continue;
        }
        if (r['setting_key'] == 'ui_onboarding') {
          onboarding = Map<String, dynamic>.from(v);
          saveOnboardingCache();
          continue;
        }
        if (r['setting_key'] == 'ui_splash') {
          splash = Map<String, dynamic>.from(v);
          saveSplashCache();
          continue;
        }
        if (r['setting_key'] == 'ui_home') {
          homeBlocksSet = true;
          homeBlocks = settingRows(v['blocks']);
          version.value++;
          continue;
        }
        if (r['setting_key'] == 'ui_events') {
          events = settingRows(v['items']);
          version.value++;
          continue;
        }
        if (r['setting_key'] == 'ui_limits') {
          limits = {
            for (final e in v.entries)
              if (num.tryParse(e.value.toString()) != null)
                e.key.toString(): num.parse(e.value.toString()),
          };
          version.value++;
          continue;
        }
        if (r['setting_key'] == 'ui_look') {
          look = Map<String, dynamic>.from(v);
          primaryHex = v['primary']?.toString();
          version.value++;
          continue;
        }
        if (r['setting_key'] == 'ui_texts') {
          setTexts({
            for (final e in v.entries)
              e.key.toString(): {
                for (final l in ((e.value as Map?) ?? const {}).entries)
                  l.key.toString(): l.value.toString(),
              },
          });
        } else {
          setLayout({
            for (final e in v.entries)
              e.key.toString(): Map<String, dynamic>.from((e.value as Map?) ?? const {}),
          });
        }
      }
    } catch (_) {}
  }

  static void setTexts(Map<String, Map<String, String>> t) {
    texts = t;
    version.value++;
  }

  static void setLayout(Map<String, Map<String, dynamic>> l) {
    layout = l;
    version.value++;
  }

  static String? text(String key, String lang) {
    final v = texts[key]?[lang];
    return (v == null || v.trim().isEmpty) ? null : v;
  }

  static bool visible(String id) => layout[id]?['visible'] != false;

  static int order(String id, int fallback) {
    final v = layout[id]?['order'];
    return v is num ? v.toInt() : fallback;
  }
}
