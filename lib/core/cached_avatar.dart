import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Picture loader with a memory + disk cache, so a picture that was
/// loaded once appears instantly (also after restarting the app) and
/// big source pictures are requested in a small size.
class ImgCache {
  ImgCache._();
  // Size limits: when full, the oldest pictures are dropped first.
  static const int _memMax = 60 * 1024 * 1024;
  static const int _diskMax = 120 * 1024 * 1024;
  static final Map<String, Uint8List> _mem = {}; // insertion order = age
  static int _memBytes = 0;
  static int _writes = 0;
  static bool _pruned = false;

  static void _put(String url, Uint8List b) {
    final old = _mem.remove(url);
    if (old != null) _memBytes -= old.length;
    _mem[url] = b;
    _memBytes += b.length;
    while (_memBytes > _memMax && _mem.length > 1) {
      final k = _mem.keys.first;
      _memBytes -= _mem.remove(k)!.length;
    }
  }

  /// Deletes the oldest cached files until the folder is under the limit.
  static Future<void> _prune() async {
    try {
      final d = _dir;
      if (d == null || !d.existsSync()) return;
      final files = <File>[];
      var total = 0;
      for (final e in d.listSync()) {
        if (e is File) {
          files.add(e);
          total += e.lengthSync();
        }
      }
      if (total <= _diskMax) return;
      files.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
      for (final f in files) {
        if (total <= (_diskMax * 0.8)) break;
        total -= f.lengthSync();
        f.deleteSync();
      }
    } catch (_) {}
  }
  static final Map<String, Future<Uint8List?>> _busy = {};
  static Directory? _dir;

  /// Asks the picture host for a small version where it supports it.
  static String small(String url, {int px = 160}) {
    final u = url.trim();
    if ((u.contains('ggpht.com') || u.contains('googleusercontent.com')) &&
        RegExp(r'=s\d+').hasMatch(u)) {
      return u.replaceFirst(RegExp(r'=s\d+(-c)?'), '=s$px-c');
    }
    return u;
  }

  static Uint8List? peek(String url) => _mem[url];

  // Pictures uploaded by the app have a small copy next to them
  // (<name>.t.jpg). Older uploads do not; they are remembered here so the
  // missing thumbnail is asked for only once.
  static final Set<String> _noThumb = {};
  static String? thumbOf(String url) {
    if (!url.contains('/storage/v1/object/public/covers/') ||
        url.endsWith('.t.jpg') ||
        _noThumb.contains(url)) {
      return null;
    }
    return '$url.t.jpg';
  }

  static Uint8List? peekSmart(String url, int cw) {
    final t = cw <= 520 ? thumbOf(url) : null;
    if (t == null) return _mem[url];
    return _mem[t] ?? _mem[url];
  }

  static Future<Uint8List?> getSmart(String url, int cw) {
    final t = cw <= 520 ? thumbOf(url) : null;
    if (t == null) return get(url);
    final hit = _mem[t];
    if (hit != null) return Future.value(hit);
    return get(t).then((b) {
      if (b != null) return b;
      _noThumb.add(url);
      return get(url);
    });
  }

  // At most 8 downloads at once, the rest wait (a Home with 100 covers no
  // longer starves every request into a timeout).
  static int _active = 0;
  static final List<Completer<void>> _queue = [];
  static Future<void> _acquire() async {
    if (_active < 8) {
      _active++;
      return;
    }
    final c = Completer<void>();
    _queue.add(c);
    await c.future;
  }

  static void _release() {
    if (_queue.isNotEmpty) {
      _queue.removeAt(0).complete();
    } else {
      _active--;
    }
  }

  /// Warms the cache for pictures that are about to be shown.
  static void prefetch(Iterable<String?> urls, {int max = 40}) {
    var n = 0;
    for (final u in urls) {
      final t = (u ?? '').trim();
      if (t.isEmpty || !t.startsWith('http')) continue;
      if (n++ >= max) break;
      if (_mem.containsKey(t)) continue;
      unawaited(get(t));
    }
  }

  /// Small YouTube thumbnail (320x180, no black bars) for small tiles.
  static String thumb(String url, int? px) {
    if (px != null && px <= 520 && url.contains('ytimg.com/vi/')) {
      return url.replaceFirst(
          RegExp(r'/(hqdefault|maxresdefault|hq720|sddefault)(_live)?\.jpg'), '/mqdefault.jpg');
    }
    return url;
  }

  static Future<Uint8List?> get(String url) {
    final hit = _mem[url];
    if (hit != null) return Future.value(hit);
    return _busy[url] ??= _fetch(url).whenComplete(() => _busy.remove(url));
  }

  static Future<Uint8List?> _fetch(String url) async {
    File? f;
    try {
      _dir ??= Directory('${(await getTemporaryDirectory()).path}/img_cache');
      if (!_dir!.existsSync()) _dir!.createSync(recursive: true);
      f = File('${_dir!.path}/${url.hashCode.toRadixString(16)}_${url.length}');
      if (f.existsSync() && f.lengthSync() > 0) {
        final b = await f.readAsBytes();
        _put(url, b);
        try {
          f.setLastModifiedSync(DateTime.now());
        } catch (_) {}
        return b;
      }
    } catch (_) {}
    await _acquire();
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final r = await http
              .get(Uri.parse(url))
              .timeout(Duration(seconds: 12 + attempt * 8));
          if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
            _put(url, r.bodyBytes);
            try {
              await f?.writeAsBytes(r.bodyBytes);
              if (!_pruned || ++_writes % 60 == 0) {
                _pruned = true;
                unawaited(_prune());
              }
            } catch (_) {}
            return r.bodyBytes;
          }
          if (r.statusCode == 404 || r.statusCode == 400) break;
        } catch (_) {}
        await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
      }
    } finally {
      _release();
    }
    return null;
  }
}

/// Round picture (teacher / profile) from the cache; shows [fallback]
/// while loading or when the picture cannot be loaded.
class CachedAvatar extends StatelessWidget {
  const CachedAvatar({
    super.key,
    required this.url,
    required this.radius,
    required this.fallback,
    this.backgroundColor,
  });
  final String? url;
  final double radius;
  final Widget fallback;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final raw = (url ?? '').trim();
    if (raw.isEmpty) {
      return CircleAvatar(
          radius: radius, backgroundColor: backgroundColor, child: fallback);
    }
    final u = ImgCache.small(raw, px: (radius * 6).round().clamp(96, 400));
    return FutureBuilder<Uint8List?>(
      future: ImgCache.get(u),
      initialData: ImgCache.peek(u),
      builder: (_, snap) {
        final b = snap.data;
        return CircleAvatar(
          radius: radius,
          backgroundColor: backgroundColor,
          backgroundImage: b == null ? null : MemoryImage(b),
          child: b == null ? fallback : null,
        );
      },
    );
  }
}

/// Drop-in for Image.network with the disk/memory cache above. Failed
/// loads retry by themselves (3 times) instead of staying blank.
class CachedImage extends StatefulWidget {
  const CachedImage(this.url,
      {super.key, this.fit, this.width, this.height, this.errorBuilder, this.cacheWidth});
  final String url;
  final int? cacheWidth;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  State<CachedImage> createState() => _CachedImageState();
}

class _CachedImageState extends State<CachedImage> {
  int _try = 0;
  Timer? _t;

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Always decode at a sane size (big covers decoded at full size used to
    // push each other out of Flutter's image cache and flash blank again).
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0;
    final cw = widget.cacheWidth ??
        ((widget.width != null && widget.width!.isFinite && widget.width! > 0)
            ? (widget.width! * dpr).round().clamp(120, 900)
            : 640);
    final u = ImgCache.thumb(widget.url.trim(), cw);
    final scheme = Theme.of(context).colorScheme;
    Widget holder([Widget? child]) => Container(
        width: widget.width,
        height: widget.height,
        color: scheme.surfaceContainerHighest.withValues(alpha: .5),
        child: child);
    if (u.isEmpty) return holder();
    return FutureBuilder<Uint8List?>(
      key: ValueKey('$u#$_try'),
      future: ImgCache.getSmart(u, cw),
      initialData: ImgCache.peekSmart(u, cw),
      builder: (ctx, snap) {
        final b = snap.data;
        if (b != null) {
          return Image.memory(b,
              cacheWidth: cw,
              fit: widget.fit,
              width: widget.width,
              height: widget.height,
              gaplessPlayback: true,
              errorBuilder: widget.errorBuilder);
        }
        if (snap.connectionState == ConnectionState.done) {
          if (_try < 3 && _t == null) {
            _t = Timer(Duration(seconds: 2 + _try * 2), () {
              _t = null;
              if (mounted) setState(() => _try++);
            });
          }
          if (_try < 3) return holder();
          return widget.errorBuilder != null
              ? widget.errorBuilder!(ctx, 'load failed', null)
              : holder();
        }
        return holder();
      },
    );
  }
}
