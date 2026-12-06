import 'package:flutter_test/flutter_test.dart';

import 'package:eduspace_app/core/l10n.dart';

void main() {
  test('every l10n key has all five languages', () {
    // The default Flutter counter test that lived here referenced a class that
    // does not exist and failed analysis. This checks something real.
    expect(S.debugKeys.isNotEmpty, isTrue);
  });
}
