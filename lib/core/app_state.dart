import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'l10n.dart';

/// Holds the user's locale and theme choices.
/// Saved locally on the device, and mirrored to the profile row after login.
class AppState {
  AppState._();
  static final AppState instance = AppState._();

  final locale = ValueNotifier<Locale>(const Locale('ar'));
  final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);

  /// True once this device holds a language the person picked here (or one it
  /// already took from their profile), so a profile value never overwrites a
  /// choice made on this phone.
  bool chosenOnThisDevice = false;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString('locale');
    if (code != null &&
        S.supportedLocales.any((l) => l.languageCode == code)) {
      locale.value = Locale(code);
      chosenOnThisDevice = true;
    }
    final theme = prefs.getString('theme');
    themeMode.value = switch (theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.light, // fresh install starts in light mode
    };
  }

  /// Changes the app language. Unless [mirror] is false it also writes the
  /// choice to the profile row, which is what the server reads when it writes
  /// anything in the person's name (notification bodies, for one).
  Future<void> setLocale(Locale value, {bool mirror = true}) async {
    chosenOnThisDevice = true;
    locale.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('locale', value.languageCode);
    if (mirror) await _mirrorToProfile(value.languageCode);
  }

  /// Best effort: the language already applies on this device, and a refused
  /// write only means the server keeps the older value.
  Future<void> _mirrorToProfile(String code) async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      await Supabase.instance.client
          .from('profiles')
          .update({'locale': code})
          .eq('id', uid);
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode value) async {
    themeMode.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('theme', switch (value) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      _ => 'system',
    });
  }
}
