import 'package:eduspace_app/core/search_norm.dart';
import 'package:flutter/widgets.dart' show TextDirection;
import 'package:flutter_test/flutter_test.dart';

/// Every search box in the app, and the global search, runs through these
/// helpers. A change here is invisible until someone types an Arabic word with
/// a hamza in it, so the behaviour is pinned.
void main() {
  group('normSearch', () {
    test('unifies the Arabic letter variants', () {
      expect(normSearch('أحمد'), 'احمد');
      expect(normSearch('إسلام'), 'اسلام');
      expect(normSearch('آية'), 'ايه');
      expect(normSearch('مدرسة'), 'مدرسه');
      expect(normSearch('مصطفى'), 'مصطفي');
      expect(normSearch('مؤمن'), 'مومن');
      expect(normSearch('رئيسي'), 'رييسي');
    });

    test('drops diacritics and tatweel', () {
      expect(normSearch('مُحَمَّد'), 'محمد');
      expect(normSearch('محـــمد'), 'محمد');
    });

    test('turns Arabic-Indic digits into latin ones', () {
      expect(normSearch('الدرس ٣'), 'الدرس 3');
      expect(normSearch('١٢٣٤٥٦٧٨٩٠'), '1234567890');
    });

    test('lowercases, decodes entities and collapses spaces', () {
      expect(normSearch('  Hello   World  '), 'hello world');
      expect(normSearch('Math &amp; Science'), 'math & science');
      expect(normSearch(''), '');
      expect(normSearch(null), '');
    });
  });

  group('matchesSearch', () {
    test('every typed word has to appear', () {
      expect(matchesSearch('python', ['Learn Python fast']), isTrue);
      expect(matchesSearch('python fast', ['Learn Python fast']), isTrue);
      expect(matchesSearch('python slow', ['Learn Python fast']), isFalse);
    });

    test('an empty query matches everything', () {
      expect(matchesSearch('', ['anything']), isTrue);
      expect(matchesSearch('   ', ['anything']), isTrue);
    });

    test('a query matches the same word spelled with another hamza', () {
      expect(matchesSearch('احمد', ['أحمد علي']), isTrue);
      expect(matchesSearch('أحمد', ['احمد علي']), isTrue);
    });

    test('null fields are skipped', () {
      expect(matchesSearch('design', [null, 'Design basics']), isTrue);
    });
  });

  group('matchesAny', () {
    test('looks inside nested maps, lists and numbers', () {
      final row = {
        'title': 'Nursing 101',
        'meta': {'hours': 12, 'tags': ['health', 'first aid']},
      };
      expect(matchesAny('nursing', row), isTrue);
      expect(matchesAny('12', row), isTrue);
      expect(matchesAny('first aid', row), isTrue);
      expect(matchesAny('chemistry', row), isFalse);
      expect(matchesAny('', row), isTrue);
    });
  });

  group('dirOfText', () {
    test('picks the direction from the first strong letter', () {
      expect(dirOfText('مرحبا', TextDirection.ltr), TextDirection.rtl);
      expect(dirOfText('hello', TextDirection.rtl), TextDirection.ltr);
      expect(dirOfText('123', TextDirection.rtl), TextDirection.rtl);
      expect(dirOfText('', TextDirection.ltr), TextDirection.ltr);
    });
  });

  group('crossLangQueries', () {
    test('an Arabic subject word also searches its English counterpart', () {
      final q = crossLangQueries('تمريض');
      expect(q, contains('nursing'));
    });

    test('an English subject word also searches its Arabic counterpart', () {
      final q = crossLangQueries('nursing basics');
      expect(q.any((x) => x.contains('تمريض')), isTrue);
    });

    test('a word with no counterpart stays one query', () {
      expect(crossLangQueries('zzzz'), ['zzzz']);
    });

    test('nothing typed means no queries', () {
      expect(crossLangQueries('   '), isEmpty);
    });
  });
}
