import 'dart:io';

import 'package:eduspace_app/core/l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every status the database can hold is shown to somebody as a label. The
/// screens build those labels as t('status_<value>'), so a status added to a
/// migration without a matching key would show the raw key in the app. This
/// test reads the migrations and checks the labels exist, in all five
/// languages.
Set<String> _statusValues() {
  final dir = Directory('supabase/migrations');
  final values = <String>{};
  if (!dir.existsSync()) return values;
  final check = RegExp(
      r"status\s+text[^;]*?check\s*\(\s*status\s+in\s*\((.*?)\)\s*\)",
      multiLine: true,
      caseSensitive: false,
      dotAll: true);
  final fallback = RegExp(r"status\s+text[^,;]*default\s+'([a-z_]+)'",
      caseSensitive: false);
  for (final f in dir.listSync().whereType<File>()) {
    if (!f.path.endsWith('.sql')) continue;
    final text = f.readAsStringSync();
    for (final m in check.allMatches(text)) {
      for (final v in RegExp(r"'([a-z_]+)'").allMatches(m.group(1)!)) {
        values.add(v.group(1)!);
      }
    }
    for (final m in fallback.allMatches(text)) {
      values.add(m.group(1)!);
    }
  }
  return values;
}

void main() {
  test('every status value in the migrations has a label in all 5 languages',
      () {
    final values = _statusValues();
    expect(values, isNotEmpty,
        reason: 'no status values found: the migrations path is wrong');
    for (final lang in ['ar', 'en', 'fr', 'es', 'de']) {
      final s = S(Locale(lang));
      for (final v in values) {
        final key = 'status_$v';
        expect(s.t(key), isNot(key),
            reason: '$key has no $lang label (status "$v" from the migrations)');
      }
    }
  });
}
