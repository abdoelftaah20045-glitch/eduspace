import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:zxing2/qrcode.dart';

/// Reads a certificate QR from a photo (phone camera app or gallery) and
/// returns the certificate number, or null. Pure Dart, free packages only.
class QrScan {
  QrScan._();

  /// Pulls the certificate number out of a scanned text: the verify link
  /// (p_number=...), a bare number, or any text containing EDU-YYYY-XXXXXX.
  static String? numberFrom(String text) {
    final t = text.trim();
    final uri = Uri.tryParse(t);
    final p = uri?.queryParameters['p_number'];
    if (p != null && p.trim().isNotEmpty) return p.trim();
    final m = RegExp(r'[A-Z]{2,6}-\d{4}-[A-Z0-9]{4,10}').firstMatch(t.toUpperCase());
    if (m != null) return m.group(0);
    return t.isEmpty || t.contains(' ') || t.length > 60 ? null : t;
  }

  static String? decode(Uint8List bytes) {
    var image = img.decodeImage(bytes);
    if (image == null) return null;
    if (image.width > 1000) image = img.copyResize(image, width: 1000);
    for (final inv in [false, true]) {
      try {
        final rgba = image.convert(numChannels: 4).getBytes(order: img.ChannelOrder.abgr);
        final src = RGBLuminanceSource(image.width, image.height, rgba.buffer.asInt32List());
        final bin = inv ? HybridBinarizer(InvertedLuminanceSource(src)) : HybridBinarizer(src);
        final r = QRCodeReader().decode(BinaryBitmap(bin));
        final n = numberFrom(r.text);
        if (n != null) return n;
      } catch (_) {}
    }
    return null;
  }

  /// Asks camera or gallery, reads the QR; null when cancelled or unreadable
  /// (a message is shown in that case).
  static Future<String?> scan(BuildContext context) async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            title: const Text('تصوير الـ QR بالكاميرا'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            title: const Text('اختيار صورة من المعرض'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (src == null) return null;
    try {
      final f = await ImagePicker().pickImage(source: src, maxWidth: 1600, imageQuality: 90);
      if (f == null) return null;
      final n = decode(await f.readAsBytes());
      if (n == null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('مقدرتش أقرأ الـ QR. قرّب الكاميرا وخلي الكود واضح وكامل في الصورة.')));
      }
      return n;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('تعذر فتح الكاميرا أو الصورة')));
      }
      return null;
    }
  }
}
