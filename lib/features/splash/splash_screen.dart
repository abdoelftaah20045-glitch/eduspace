import 'package:flutter/material.dart';

import '../ai/ai_fab.dart';

import '../../core/app_lockup.dart';
import '../../core/l10n.dart';
import '../../core/remote_ui.dart';
import '../auth/auth_gate.dart';

/// Animated splash: logo scales and fades in over a brand gradient,
/// tagline slides up, then routes to the auth gate.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => aiFabHidden.value++);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );
    _boot();
  }

  Future<void> _boot() async {
    await RemoteUi.loadSplashCache().timeout(const Duration(milliseconds: 400),
        onTimeout: () {});
    if (!mounted) return;
    final secs = (RemoteUi.splash['seconds'] is num)
        ? (RemoteUi.splash['seconds'] as num).toDouble().clamp(1.5, 8.0)
        : 2.8;
    _controller.duration = Duration(milliseconds: (secs * 1000).round());
    setState(() {});
    _controller.forward();
    Future.delayed(
        Duration(milliseconds: (secs * 1000).round() + 400), _goNext);
  }

  void _goNext() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => const AuthGate(),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 400),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => aiFabHidden.value--);
    _controller.dispose();
    super.dispose();
  }

  /// Logo entrance. [d] is the main 0..1 progress (with bounce), [q] the squash.
  Widget _logoAnim(Widget child, String anim, double h, double d, double q) {
    final p = _controller.value;
    final e = Curves.easeOutCubic.transform((p / 0.45).clamp(0.0, 1.0));
    final o = e.clamp(0.0, 1.0);
    switch (anim) {
      case 'fade':
        return Opacity(opacity: o, child: child);
      case 'zoom':
        final v = Curves.elasticOut.transform((p / 0.55).clamp(0.0, 1.0));
        return Opacity(opacity: o, child: Transform.scale(scale: v, child: child));
      case 'zoom_out':
        return Opacity(opacity: o, child: Transform.scale(scale: 2.4 - 1.4 * e, child: child));
      case 'slide_up':
        return Opacity(opacity: o, child: Transform.translate(offset: Offset(0, (1 - e) * h * 0.3), child: child));
      case 'slide_down':
        return Opacity(opacity: o, child: Transform.translate(offset: Offset(0, -(1 - e) * h * 0.3), child: child));
      case 'slide_left':
        return Opacity(opacity: o, child: Transform.translate(offset: Offset((1 - e) * 300, 0), child: child));
      case 'slide_right':
        return Opacity(opacity: o, child: Transform.translate(offset: Offset(-(1 - e) * 300, 0), child: child));
      case 'spin':
        return Opacity(
            opacity: o,
            child: Transform.rotate(angle: (1 - e) * 6.2832, child: Transform.scale(scale: e, child: child)));
      case 'flip':
        return Opacity(
            opacity: o,
            child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.001)
                  ..rotateY((1 - e) * 1.5708),
                child: child));
      case 'swing':
        final v = Curves.easeOutBack.transform((p / 0.5).clamp(0.0, 1.0));
        return Opacity(
            opacity: o,
            child: Transform.rotate(angle: (1 - v) * -0.6, alignment: Alignment.topCenter, child: child));
      case 'pulse':
        final base = 0.6 + 0.4 * e;
        final beat = p > 0.45 ? 0.04 * (1 - ((p - 0.45) / 0.55)) * (p * 40 % 2 < 1 ? 1 : -1) : 0.0;
        return Opacity(opacity: o, child: Transform.scale(scale: base + beat, child: child));
      case 'rise_bounce':
        final v = Curves.bounceOut.transform((p / 0.5).clamp(0.0, 1.0));
        return Opacity(opacity: o, child: Transform.translate(offset: Offset(0, (1 - v) * h * 0.25), child: child));
      default:
        return Transform.translate(
          offset: Offset(0, (1 - d) * -(h * 0.6)),
          child: Transform(
            alignment: Alignment.bottomCenter,
            transform: Matrix4.diagonal3Values(1 + 0.10 * q, 1 - 0.14 * q, 1),
            child: child,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final sp = RemoteUi.splash;
    final customSlogan = '${sp['slogan'] ?? ''}'.trim();
    final slogan = sp['show_slogan'] == false
        ? ''
        : (customSlogan.isNotEmpty ? customSlogan : s.t('splash_tagline'));
    final bg1 = RemoteUi.hexColor('${sp['bg1'] ?? ''}') ?? const Color(0xFFEFF6FF);
    final bg2 = RemoteUi.hexColor('${sp['bg2'] ?? ''}') ?? const Color(0xFFDBEAFE);
    final sloganColor =
        RemoteUi.hexColor('${sp['slogan_color'] ?? ''}') ?? const Color(0xFFD96A43);
    final anim = '${sp['anim'] ?? 'drop'}';
    final sloganAnim = '${sp['slogan_anim'] ?? 'type'}';
    final h = MediaQuery.of(context).size.height;
    // Logo: falls from above and lands with a bounce and a small squash.
    final drop = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.42, curve: Curves.bounceOut),
    );
    final squash = TweenSequence<double>([
      TweenSequenceItem(tween: ConstantTween(0.0), weight: 22),
      TweenSequenceItem(
          tween: Tween(begin: 0.0, end: 1.0)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 4),
      TweenSequenceItem(
          tween: Tween(begin: 1.0, end: 0.0)
              .chain(CurveTween(curve: Curves.easeOutBack)),
          weight: 10),
      TweenSequenceItem(tween: ConstantTween(0.0), weight: 64),
    ]).animate(_controller);
    // Slogan: written live, letter by letter.
    final write = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.5, 0.95, curve: Curves.easeInOut),
    );
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [bg1, bg2],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedBuilder(
                animation: _controller,
                builder: (_, child) => _logoAnim(child!, anim, h, drop.value, squash.value),
                child: const AppLockup(width: 280),
              ),
              const SizedBox(height: 28),
              AnimatedBuilder(
                animation: write,
                builder: (_, __) {
                  final w = write.value;
                  final isType = sloganAnim == 'type';
                  final n = isType ? (slogan.characters.length * w).ceil() : slogan.characters.length;
                  final shown = sloganAnim == 'none' ? slogan : slogan.characters.take(n).toString();
                  Widget t = SizedBox(
                    height: 36,
                    child: Text(
                      shown,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: sloganColor,
                        fontFamily: 'Marhey',
                        fontSize: 22,
                      ),
                    ),
                  );
                  switch (sloganAnim) {
                    case 'fade':
                      t = Opacity(opacity: w.clamp(0.0, 1.0), child: t);
                    case 'slide_up':
                      t = Opacity(
                          opacity: w.clamp(0.0, 1.0),
                          child: Transform.translate(offset: Offset(0, (1 - w) * 30), child: t));
                    case 'zoom':
                      t = Opacity(
                          opacity: w.clamp(0.0, 1.0),
                          child: Transform.scale(scale: 0.5 + 0.5 * w, child: t));
                  }
                  return t;
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
