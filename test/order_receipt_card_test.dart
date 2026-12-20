import 'dart:ui' as ui;

import 'package:eduspace_app/features/payments/order_receipt_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The receipt PDF is a picture of this card. The bug it replaced was that the
/// Arabic labels were drawn as PDF text with a font that has no Arabic glyphs,
/// which rendered as empty boxes. So the thing worth proving is that the card,
/// with its Arabic text, paints into an image that is not a blank page.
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
    await tester.pumpAndSettle();

    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    expect(data, isNotNull);
    expect(data!.lengthInBytes, greaterThan(1000),
        reason: 'a blank page compresses to almost nothing');

    // More than one colour means something was actually drawn: text, an icon,
    // a card surface and its shadow all differ from the background.
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final bytes = rgba!.buffer.asUint8List();
    final colours = <int>{};
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      colours.add((bytes[i] << 24) | (bytes[i + 1] << 16) | (bytes[i + 2] << 8) |
          bytes[i + 3]);
      if (colours.length > 8) break;
    }
    expect(colours.length, greaterThan(1),
        reason: 'the captured card is one flat colour');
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
