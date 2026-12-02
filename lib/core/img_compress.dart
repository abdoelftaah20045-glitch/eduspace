import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A picture ready for upload: the full version plus a small thumbnail.
class ImgPack {
  ImgPack(this.full, this.thumb, this.ext);
  final Uint8List full;
  final Uint8List thumb;
  final String ext; // '.jpg' or '.png'
}

/// Shrinks pictures on the device before upload (max width 1280, quality
/// 80) and makes a 400 px thumbnail for lists. Pictures with transparency
/// stay PNG so logos keep their background. Returns null when the picture
/// cannot be read (the caller then uploads the original).
class ImgCompress {
  ImgCompress._();

  static Future<ImgPack?> pack(Uint8List bytes,
      {int maxW = 1280, int thumbW = 400}) async {
    try {
      final r = await compute(_work, [bytes, maxW, thumbW]);
      if (r == null) return null;
      return ImgPack(r[0] as Uint8List, r[1] as Uint8List, r[2] as String);
    } catch (_) {
      return null;
    }
  }
}

List<Object>? _work(List<Object> a) {
  final bytes = a[0] as Uint8List;
  final maxW = a[1] as int;
  final thumbW = a[2] as int;
  final src = img.decodeImage(bytes);
  if (src == null) return null;
  final alpha = src.hasAlpha;
  img.Image sized(int w) =>
      src.width > w ? img.copyResize(src, width: w) : src;
  Uint8List enc(img.Image i, int q) => alpha
      ? Uint8List.fromList(img.encodePng(i))
      : Uint8List.fromList(img.encodeJpg(i, quality: q));
  var full = enc(sized(maxW), 80);
  // Never make a picture bigger than the original.
  if (full.length >= bytes.length && src.width <= maxW) {
    full = bytes;
    return [full, enc(sized(thumbW), 75), alpha ? '.png' : ''];
  }
  return [full, enc(sized(thumbW), 75), alpha ? '.png' : '.jpg'];
}
