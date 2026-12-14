import 'package:eduspace_app/core/l10n.dart';
import 'package:eduspace_app/features/certificates/certificate_status.dart';
import 'package:flutter_test/flutter_test.dart';

/// The public verification page must not call a revoked certificate cancelled.
void main() {
  bool has(String k) => S.debugKeys.contains(k);

  test('a missing certificate says not found', () {
    expect(verifyStatusKey('not_found', found: false, valid: false, hasKey: has),
        'cert_not_found');
  });

  test('a valid certificate says valid', () {
    expect(verifyStatusKey('valid', found: true, valid: true, hasKey: has),
        'cert_valid');
  });

  test('a revoked certificate says revoked', () {
    expect(verifyStatusKey('revoked', found: true, valid: false, hasKey: has),
        'status_revoked');
  });

  test('an expired certificate says expired', () {
    expect(verifyStatusKey('expired', found: true, valid: false, hasKey: has),
        'status_expired');
  });

  test('an unknown status falls back to the cancelled wording, not a raw key', () {
    expect(verifyStatusKey('teleported', found: true, valid: false, hasKey: has),
        'status_cancelled');
    expect(verifyStatusKey(null, found: true, valid: false, hasKey: has),
        'status_cancelled');
    expect(verifyStatusKey('  ', found: true, valid: false, hasKey: has),
        'status_cancelled');
  });
}
