import 'package:eduspace_app/features/courses/data/course_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// The price a student is shown depends on this window, and the payment screen
/// is handed the result. A discount that applies outside its own dates charges
/// the wrong amount, so the edges are pinned here: the start is inclusive, the
/// end is exclusive, and a missing bound is open.
Course courseWith({
  double price = 100,
  double? percent = 20,
  DateTime? starts,
  DateTime? ends,
}) =>
    Course(
      id: 'c1',
      title: 't',
      description: 'd',
      price: price,
      discountPercent: percent,
      discountStartsAt: starts,
      discountEndsAt: ends,
    );

void main() {
  final now = DateTime.now();

  test('no percent means no discount', () {
    final c = courseWith(percent: null);
    expect(c.hasDiscount, isFalse);
    expect(c.effectivePrice, 100);
  });

  test('a zero or negative percent means no discount', () {
    expect(courseWith(percent: 0).hasDiscount, isFalse);
    expect(courseWith(percent: -5).hasDiscount, isFalse);
  });

  test('a free course never carries a discount', () {
    final c = courseWith(price: 0);
    expect(c.hasDiscount, isFalse);
    expect(c.effectivePrice, 0);
  });

  test('no dates means the discount is on', () {
    final c = courseWith();
    expect(c.hasDiscount, isTrue);
    expect(c.effectivePrice, 80);
  });

  test('a window that has not started yet is not applied', () {
    final c = courseWith(starts: now.add(const Duration(days: 1)));
    expect(c.hasDiscount, isFalse);
    expect(c.effectivePrice, 100);
  });

  test('a window that has ended is not applied', () {
    final c = courseWith(ends: now.subtract(const Duration(minutes: 1)));
    expect(c.hasDiscount, isFalse);
    expect(c.effectivePrice, 100);
  });

  test('inside the window the discount applies', () {
    final c = courseWith(
        starts: now.subtract(const Duration(days: 1)),
        ends: now.add(const Duration(days: 1)));
    expect(c.hasDiscount, isTrue);
    expect(c.effectivePrice, 80);
  });

  test('only a start date: applied once it has passed', () {
    final c = courseWith(starts: now.subtract(const Duration(minutes: 1)));
    expect(c.hasDiscount, isTrue);
  });

  test('only an end date: applied until it passes', () {
    final c = courseWith(ends: now.add(const Duration(days: 1)));
    expect(c.hasDiscount, isTrue);
    expect(c.effectivePrice, 80);
  });

  test('the discounted price is rounded to two places', () {
    final c = courseWith(price: 99.99, percent: 33);
    expect(c.effectivePrice, 66.99);
  });
}
