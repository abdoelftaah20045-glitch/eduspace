import 'package:eduspace_app/core/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every key resolves to a real string in all 5 languages', () {
    for (final lang in ['ar', 'en', 'fr', 'es', 'de']) {
      final s = S(Locale(lang));
      for (final k in S.debugKeys) {
        final v = s.t(k);
        expect(v.trim().isNotEmpty, true, reason: '$k empty in $lang');
      }
    }
  });

  test('every placeholder a key uses survives into all 5 languages', () {
    // This used to look for {count} only. A value that drops {n} renders a
    // sentence with no number in it, which reads as a bug in the screen rather
    // than a missing translation, so every placeholder is compared now.
    final ph = RegExp(r'\{[a-zA-Z0-9_]+\}');
    Set<String> of(String v) => ph.allMatches(v).map((m) => m.group(0)!).toSet();
    final broken = <String>[];
    S.debugValues.forEach((key, byLang) {
      final base = of(byLang['ar'] ?? '');
      for (final e in byLang.entries) {
        final here = of(e.value);
        if (!here.containsAll(base) || !base.containsAll(here)) {
          broken.add('$key/${e.key}');
        }
      }
    });
    expect(broken, isEmpty, reason: 'placeholder differs: ${broken.join(', ')}');
  });

  test('no value carries a raw newline', () {
    final broken = <String>[];
    S.debugValues.forEach((key, byLang) {
      byLang.forEach((l, v) {
        if (v.contains('\n') || v.contains('\r')) broken.add('$key/$l');
      });
    });
    expect(broken, isEmpty, reason: 'newline in: ${broken.join(', ')}');
  });

  test('no key leans on the Arabic fallback for a missing language', () {
    // t() returns Arabic when a language has no line, so a key with only some
    // languages still renders - in Arabic - for the others. Read the table
    // itself: every key must carry a non-empty line in all five languages.
    const langs = ['ar', 'en', 'fr', 'es', 'de'];
    final broken = <String>[];
    S.debugValues.forEach((key, byLang) {
      for (final l in langs) {
        if ((byLang[l] ?? '').trim().isEmpty) broken.add('$key/$l');
      }
    });
    expect(broken, isEmpty, reason: 'missing: ${broken.join(', ')}');
  });

  test('Arabic is the default fallback for unknown keys', () {
    expect(S(const Locale('ar')).t('no_such_key_xyz'), 'no_such_key_xyz');
  });
}
