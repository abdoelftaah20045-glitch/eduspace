import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:google_fonts/google_fonts.dart';

import 'remote_ui.dart';

// Nursing palette approved by the owner: teal brand, medical green, white surfaces.
const _seed = Color(0xFF00897B);
const _lightBg = Color(0xFFFFFFFF);

ThemeData _base(ColorScheme scheme) {
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((st) =>
          st.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest),
      thumbColor: WidgetStateProperty.resolveWith((st) =>
          st.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 1,
      backgroundColor: scheme.surface,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 12),
      minVerticalPadding: 6,
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      showDragHandle: true,
    ),
    dividerTheme: const DividerThemeData(space: 1, thickness: 0.8),
    cardTheme: CardThemeData(
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
          side: BorderSide(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.symmetric(vertical: 6),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
  );
}

ThemeData buildLightTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: RemoteUi.primaryColor ?? _seed,
    brightness: Brightness.light,
  ).copyWith(
    primary: RemoteUi.primaryColor ?? _seed,
    onPrimary: Colors.white,
    surface: Colors.white,
    surfaceContainerHighest: const Color(0xFFE3F1EF),
  );
  return _styled(_base(scheme).copyWith(
    scaffoldBackgroundColor: _lightBg,
    appBarTheme: const AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 1,
      surfaceTintColor: Colors.transparent,
      backgroundColor: _lightBg,
      foregroundColor: Color(0xFF0B1F1D),
    ),
  ), false);
}

ThemeData buildDarkTheme() {
  // Soft, calm dark: deep teal-black instead of slate-navy, muted icons.
  const bg = Color(0xFF0F1A19);
  const surf = Color(0xFF162523);
  const text = Color(0xFFE3EFED);
  final scheme = ColorScheme.fromSeed(
    seedColor: RemoteUi.primaryColor ?? _seed,
    brightness: Brightness.dark,
  ).copyWith(
    primary: RemoteUi.primaryColor != null
        ? Color.lerp(RemoteUi.primaryColor!, Colors.white, .25)!
        : const Color(0xFF4DD0C4),
    onPrimary: const Color(0xFF00332E),
    surface: surf,
    onSurface: text,
    surfaceContainerHighest: const Color(0xFF1F302E),
    onSurfaceVariant: const Color(0xFFA8BDB9),
    outline: const Color(0xFF3A524E),
  );
  return _styled(_base(scheme).copyWith(
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    iconTheme: const IconThemeData(color: Color(0xFFA8BDB9)),
    appBarTheme: const AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: bg,
      foregroundColor: text,
      iconTheme: IconThemeData(color: Color(0xFFA8BDB9)),
    ),
    cardTheme: CardThemeData(
      color: surf,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: RoundedRectangleBorder(
          side: const BorderSide(color: Color(0xFF2A3E3B)),
          borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.symmetric(vertical: 6),
    ),
    dividerColor: const Color(0xFF2A3E3B),
  ), true);
}

/// Admin-chosen font, text color and background (ui_look), applied on top of
/// the base light/dark theme. Anything not set keeps the built-in look.
ThemeData _styled(ThemeData t, bool dark) {
  var tt = t.textTheme;
  final font = '${RemoteUi.look['font'] ?? ''}'.trim();
  if (font.isNotEmpty) {
    try {
      tt = GoogleFonts.getTextTheme(font, tt);
    } catch (_) {}
  }
  final tc = RemoteUi.hexColor('${RemoteUi.look[dark ? 'text_dark' : 'text_light'] ?? ''}');
  if (tc != null) {
    try {
      tt = tt.apply(bodyColor: tc, displayColor: tc);
    } catch (_) {}
  }
  var out = t.copyWith(textTheme: tt);
  if (tc != null) {
    out = out.copyWith(colorScheme: out.colorScheme.copyWith(onSurface: tc));
  }
  final bg = RemoteUi.hexColor('${RemoteUi.look[dark ? 'bg_dark' : 'bg_light'] ?? ''}');
  if (bg != null) {
    out = out.copyWith(
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      appBarTheme: out.appBarTheme.copyWith(backgroundColor: bg),
    );
  }
  if (font.isNotEmpty) {
    try {
      out = out.copyWith(
        appBarTheme: out.appBarTheme.copyWith(
            titleTextStyle: GoogleFonts.getFont(font,
                fontSize: 20, fontWeight: FontWeight.w600, color: tc ?? out.appBarTheme.foregroundColor)),
      );
    } catch (_) {}
  }
  return out;
}
