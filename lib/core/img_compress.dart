
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A picture ready for upload: the full version plus a small thumbnail.
class ImgPack {
  ImgPack(this.full, this.thumb, this.ext);
  final Uint8List full;
  final Uint8List thumb;
  final String ext; // '.webp', '.jpg' or '.png'
}

/// Shrinks pictures on the device before upload (max width 1280) and makes a
/// 400 px thumbnail for lists. The full picture is WebP for photographs (the
/// spec asks for it, and it is smaller than JPEG on a weak connection) and PNG
/// when it has transparency, so logos keep their background. The thumbnail
/// stays JPEG because it is uploaded next to the picture as "<name>.t.jpg"
/// and the loader looks for exactly that name. Returns null when the picture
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
  Uint8List thumb() => alpha
      ? Uint8List.fromList(img.encodePng(sized(thumbW)))
      : Uint8List.fromList(img.encodeJpg(sized(thumbW), quality: 75));
  Uint8List full;
  String ext;
  if (alpha) {
    full = Uint8List.fromList(img.encodePng(sized(maxW)));
    ext = '.png';
  } else {
    // Both are encoded and the smaller one wins, so a picture is never bigger
    // than the JPEG this used to upload.
    final jpg = Uint8List.fromList(img.encodeJpg(sized(maxW), quality: 80));
    final webp = Uint8List.fromList(img.encodeWebP(sized(maxW),
        lossless: false, quality: 75, method: 2));
    final useWebp = webp.length < jpg.length;
    full = useWebp ? webp : jpg;
    ext = useWebp ? '.webp' : '.jpg';
  }
  // Never make a picture bigger than the original.
  if (full.length >= bytes.length && src.width <= maxW) {
    return [bytes, thumb(), alpha ? '.png' : ''];
  }
  return [full, thumb(), ext];
}
