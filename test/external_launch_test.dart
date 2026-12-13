import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The spec's rule is that nothing opens outside the app: videos, PDFs, books
/// and description links all stay inside. Two places are allowed to leave, and
/// both are on purpose:
///
/// - settings/about_screen.dart opens a mailto: so the message goes to the
///   phone's mail app, which is what a mail link is for;
/// - admin/admin_youtube_screen.dart opens Google's OAuth verification link,
///   and Google refuses to complete that flow in an embedded webview.
///
/// Anything else that reaches LaunchMode.externalApplication is a new hole in
/// that rule, so this test names the exceptions and fails on a third.
void main() {
  const allowed = {
    'lib/features/settings/about_screen.dart',
    'lib/features/admin/admin_youtube_screen.dart',
  };

  test('only the two known places open something outside the app', () {
    final found = <String>{};
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      if (!src.contains('LaunchMode.externalApplication')) continue;
      // Comment lines mentioning it do not launch anything.
      final code = src
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      if (code.contains('LaunchMode.externalApplication')) {
        found.add(f.path.replaceAll('\\', '/'));
      }
    }
    expect(found.difference(allowed), isEmpty,
        reason: 'new external launch outside the app');
    expect(allowed.difference(found), isEmpty,
        reason: 'an allowed external launch disappeared; update this list');
  });

  test('an in-app browser view is still allowed for a submission link', () {
    // The admin opens a student's link in an in-app browser, which the rule
    // permits: it stays inside the app.
    final src = File('lib/features/admin/admin_submissions_screen.dart')
        .readAsStringSync();
    expect(src.contains('LaunchMode.inAppBrowserView'), isTrue);
  });
}
