import 'package:eduspace_app/core/daily_fact.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Home fact card shows one fact a day in the order the admin arranged,
/// and picks the reader's language with an Arabic fallback. Both are pure
/// functions over admin-written data, so they are pinned here.
void main() {
  group('DailyFacts.forDay', () {
    final a = DailyFact({'ar': 'حقيقة أ'});
    final b = DailyFact({'ar': 'حقيقة ب'});
    final c = DailyFact({'ar': 'حقيقة ج'});

    test('no facts means no card', () {
      expect(DailyFacts.forDay(const [], DateTime(2026, 1, 1)), isNull);
    });

    test('a single fact stays all year', () {
      expect(DailyFacts.forDay([a], DateTime(2026, 1, 1)), a);
      expect(DailyFacts.forDay([a], DateTime(2026, 8, 9)), a);
    });

    test('each day moves one step and the list wraps', () {
      final items = [a, b, c];
      expect(DailyFacts.forDay(items, DateTime(2026, 1, 1)), a);
      expect(DailyFacts.forDay(items, DateTime(2026, 1, 2)), b);
      expect(DailyFacts.forDay(items, DateTime(2026, 1, 3)), c);
      expect(DailyFacts.forDay(items, DateTime(2026, 1, 4)), a);
    });

    test('the same day always gives the same fact', () {
      final items = [a, b, c];
      expect(DailyFacts.forDay(items, DateTime(2026, 5, 5, 7)),
          DailyFacts.forDay(items, DateTime(2026, 5, 5, 23)));
    });
  });

  group('DailyFact', () {
    test('reads the reader language when it exists', () {
      final f = DailyFact({'ar': 'عربي', 'en': 'English', 'fr': 'Français'});
      expect(f.forLanguage('en'), 'English');
      expect(f.forLanguage('fr'), 'Français');
    });

    test('falls back to Arabic, then to any language that has text', () {
      expect(DailyFact({'ar': 'عربي', 'en': 'English'}).forLanguage('de'), 'عربي');
      expect(DailyFact({'en': 'English'}).forLanguage('de'), 'English');
      expect(DailyFact({}).forLanguage('de'), '');
    });

    test('empty languages are dropped and blank rows count as empty', () {
      final f = DailyFact.fromJson({'ar': '  ', 'en': ' Kept ', 'fr': ''});
      expect(f.toJson(), {'en': 'Kept'});
      expect(f.isEmpty, isFalse);
      expect(DailyFact.fromJson({'ar': ' ', 'en': ''}).isEmpty, isTrue);
    });
  });
}
