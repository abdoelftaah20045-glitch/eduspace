import 'package:eduspace_app/features/admin/data/admin_repo.dart';
import 'package:flutter_test/flutter_test.dart';

/// Being an admin of one organization must not make the app offer the admin
/// panel inside another organization: the database's is_tenant_admin() refuses
/// that person, so every screen behind the panel would fail on its first write.
void main() {
  Map<String, dynamic> row(String name, String? tenant) => {
        'roles': {'name': name, 'tenant_id': tenant},
      };

  test('an admin role of the organization on screen counts', () {
    expect(AdminRepository.holdsAdminRole([row('admin', 't1')], 't1'), isTrue);
  });

  test('an admin role of another organization does not count', () {
    expect(AdminRepository.holdsAdminRole([row('admin', 't2')], 't1'), isFalse);
  });

  test('a global admin role (no organization) counts anywhere', () {
    expect(AdminRepository.holdsAdminRole([row('admin', null)], 't1'), isTrue);
    expect(AdminRepository.holdsAdminRole([row('super_admin', null)], 't9'),
        isTrue);
  });

  test('a non-admin role does not count, whatever its organization', () {
    expect(AdminRepository.holdsAdminRole([row('instructor', 't1')], 't1'),
        isFalse);
  });

  test('one matching row is enough among several', () {
    expect(
        AdminRepository.holdsAdminRole(
            [row('instructor', 't1'), row('admin', 't2'), row('admin', 't1')],
            't1'),
        isTrue);
  });

  test('an empty or malformed answer counts as no access', () {
    expect(AdminRepository.holdsAdminRole([], 't1'), isFalse);
    expect(AdminRepository.holdsAdminRole([<String, dynamic>{}], 't1'), isFalse);
    expect(AdminRepository.holdsAdminRole([{'roles': null}], 't1'), isFalse);
    expect(AdminRepository.holdsAdminRole([{'roles': 'admin'}], 't1'), isFalse);
  });
}
