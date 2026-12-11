import 'package:eduspace_app/features/tenancy/data/tenancy_repo.dart';
import 'package:flutter_test/flutter_test.dart';

/// isMissingSchema decides whether a failed read means "the SQL file has not
/// been run yet" or "something really went wrong". Several screens now use it
/// to choose between hiding a feature and telling the person it failed, so
/// both directions are pinned here.
void main() {
  test('an un-run SQL file is recognised', () {
    expect(
        TenancyRepository.isMissingSchema(
            Exception('PostgrestException(message: Could not find the table '
                "'public.assignment_starts' in the schema cache, code: PGRST205)")),
        isTrue);
    expect(
        TenancyRepository.isMissingSchema(
            Exception('PostgrestException(message: Could not find the function '
                'public.my_scopes, code: PGRST202)')),
        isTrue);
    expect(
        TenancyRepository.isMissingSchema(
            Exception('PostgresException(message: relation "home_facts" does '
                'not exist, code: 42P01)')),
        isTrue);
    expect(
        TenancyRepository.isMissingSchema(
            Exception('PostgresException(message: function issue_certificate'
                '(uuid) does not exist, code: 42883)')),
        isTrue);
  });

  test('a real failure is not mistaken for one', () {
    expect(
        TenancyRepository.isMissingSchema(
            Exception('SocketException: Failed host lookup')),
        isFalse);
    expect(
        TenancyRepository.isMissingSchema(
            Exception('PostgrestException(message: permission denied for '
                'table certificates, code: 42501)')),
        isFalse);
    expect(
        TenancyRepository.isMissingSchema(
            Exception('PostgrestException(message: duplicate key value, '
                'code: 23505)')),
        isFalse);
    expect(
        TenancyRepository.isMissingSchema(
            Exception('TimeoutException after 0:00:20.000000')),
        isFalse);
  });
}
