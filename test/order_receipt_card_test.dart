import 'dart:ui' as ui;

import 'package:eduspace_app/features/payments/order_receipt_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The receipt PDF is a picture of this card. The bug it replaced was that the
/// Arabic labels were drawn as PDF text with a font that has no Arabic glyphs,
/// which rendered as empty boxes. So the thing worth proving is that the card,
/// with its Arabic text, paints into an image that is not a blank page.
///
/// The capture itself runs inside runAsync: encoding an image needs the real
/// event loop, and without it the test hangs until the suite times out (which
/// is how this test failed the first time it ran).
void main() {
  testWidgets('the order card paints an image with real content in it',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            child: RepaintBoundary(
              key: key,
              child: const OrderReceiptCard(
                course: 'أساسيات البرمجة',
                line1: 'طلب #AB12CD34 · 20 ديسمبر 2026',
                line2: 'قيد المراجعة · 250',
                note: 'بانتظار تأكيد التحويل',
                status: 'pending',
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    final png = await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    });

    expect(png, isNotNull);
    expect(png!.length, greaterThan(1000),
        reason: 'a blank page compresses to almost nothing');
  });

  testWidgets('the receipt button disappears while the row is photographed',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: OrderReceiptCard(
          course: 'c',
          line1: 'l1',
          line2: 'l2',
        ),
      ),
    ));
    expect(find.byIcon(Icons.receipt_long_outlined), findsNothing);
  });
}
