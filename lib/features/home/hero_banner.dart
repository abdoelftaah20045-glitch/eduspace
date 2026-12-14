import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/cached_avatar.dart';

/// One slide of the Home hero carousel.
class HeroSlide {
  const HeroSlide({required this.title, this.subtitle = '', this.image, this.fallbackImage, this.cta = '', required this.onTap});
  final String? fallbackImage;
  final String title;
  final String subtitle;
  final String? image;
  final String cta;
  final VoidCallback onTap;
}

/// Auto-playing hero banner. [fixed] slides (admin banners) come first, then
/// video slides from [more]. It only goes forward: when the end is near, a
/// new batch of different videos is appended, so every rotation shows other
/// videos. Pauses while the user touches it. Wide screens (tablets) get a
/// narrower, 16:9 slide centred in the page.
class HeroBanner extends StatefulWidget {
  const HeroBanner({super.key, required this.fixed, required this.more, this.batch = 5, this.seconds = 4});
  final List<HeroSlide> fixed;
  final List<HeroSlide> Function(int n) more;
  final int batch;

  /// How long one slide stays before the next one, set by the admin in the
  /// limits screen and defaulting to the four seconds it always used.
  final int seconds;

  @override
  State<HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends State<HeroBanner> {
  PageController _page = PageController(viewportFraction: .92);
  double _vf = .92;
  Timer? _timer;
  int _index = 0;
  bool _touching = false;
  late List<HeroSlide> _slides;
  late int _cycle;

  @override
  void initState() {
    super.initState();
    _slides = [...widget.fixed, ...widget.more(widget.batch)];
    _cycle = _slides.length;
    ImgCache.prefetch(_slides.map((x) => x.image), max: 12);
    _startTimer();
  }

  /// The admin sets the seconds on the limits screen. Without this the timer
  /// kept the value it was built with, so a changed interval only reached the
  /// phone on the next app start.
  @override
  void didUpdateWidget(HeroBanner old) {
    super.didUpdateWidget(old);
    if (old.seconds != widget.seconds) {
      _timer?.cancel();
      _startTimer();
    }
  }

  void _startTimer() {
    _timer = Timer.periodic(
        Duration(seconds: widget.seconds < 2 ? 2 : widget.seconds), (_) {
      if (_touching || !mounted || !_page.hasClients || _slides.length < 2) return;
      if (_index + 2 >= _slides.length) {
        final extra = widget.more(widget.batch);
        if (extra.isNotEmpty) {
          ImgCache.prefetch(extra.map((x) => x.image), max: 12);
          setState(() => _slides = [..._slides, ...extra]);
        }
      }
      if (_index + 1 >= _slides.length) return;
      _page.animateToPage(_index + 1,
          duration: const Duration(milliseconds: 550), curve: Curves.easeInOutCubic);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _page.dispose();
    super.dispose();
  }

  void _setFraction(double vf) {
    if ((vf - _vf).abs() < .001) return;
    final old = _page;
    _vf = vf;
    _page = PageController(viewportFraction: vf, initialPage: _index);
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  Widget build(BuildContext context) {
    if (_slides.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final wide = w >= 600;
        // Tablets show 2-3 slides at once (a carousel, not one big picture).
        final vf = w >= 900 ? .32 : (wide ? .48 : .92);
        _setFraction(vf);
        final h = wide ? ((w * vf - 8) * 9 / 16).clamp(150.0, 320.0) : 170.0;
        final n = _cycle > 0 ? _cycle : _slides.length;
        return Column(children: [
        SizedBox(
          height: h,
          child: Listener(
            onPointerDown: (_) => _touching = true,
            onPointerUp: (_) => _touching = false,
            onPointerCancel: (_) => _touching = false,
            child: PageView.builder(
              controller: _page,
              itemCount: _slides.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (_, i) {
                final s = _slides[i];
                final img = s.image ?? '';
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: s.onTap,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Stack(fit: StackFit.expand, children: [
                        if (img.isNotEmpty)
                          CachedImage(img,
                              cacheWidth: wide ? 640 : 720,
                              fit: BoxFit.cover,
                              width: double.infinity,
                              errorBuilder: (_, __, ___) => (s.fallbackImage ?? '').isNotEmpty
                                  ? CachedImage(s.fallbackImage!,
                                      fit: BoxFit.cover,
                                      width: double.infinity,
                                      errorBuilder: (_, __, ___) =>
                                          Container(color: scheme.primaryContainer))
                                  : Container(color: scheme.primaryContainer))
                        else
                          Container(
                              decoration: BoxDecoration(
                                  gradient: LinearGradient(colors: [
                            scheme.primary,
                            scheme.primary.withValues(alpha: .65)
                          ]))),
                        Container(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x00000000), Color(0xCC000000)]),
                          ),
                        ),
                        PositionedDirectional(
                          start: 16,
                          end: 16,
                          bottom: 14,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(s.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontSize: wide ? 22 : 18,
                                        fontWeight: FontWeight.w800)),
                                if (s.subtitle.isNotEmpty)
                                  Text(s.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: Colors.white70, fontSize: wide ? 14.5 : 12.5)),
                                if (s.cta.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                                    decoration: BoxDecoration(
                                        color: scheme.primary,
                                        borderRadius: BorderRadius.circular(20)),
                                    child: Text(s.cta,
                                        style: TextStyle(
                                            color: scheme.onPrimary,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 12.5)),
                                  ),
                                ],
                              ]),
                        ),
                      ]),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (n > 1) ...[
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < n; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _index % n ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(
                    color: i == _index % n ? scheme.primary : scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(3)),
              ),
          ]),
        ],
        ]);
      }),
    );
  }
}
