import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../data/catalog/tmdb.dart';
import 'shell.dart';
import '../../data/profiles/profiles.dart';
import '../profiles/profiles_page.dart' show WhoIsWatchingPage;

/// Boot animation: the red CineAniPlex emblem rises in with a pulsing crimson
/// glow aura, a metallic light sweep crosses the mark, the CineAniPlex wordmark
/// animates in letter-by-letter, followed by the tagline.
class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _leaving = false;

  Animation<double> _seg(double a, double b,
          [Curve curve = Curves.easeOutCubic]) =>
      CurvedAnimation(parent: _c, curve: Interval(a, b, curve: curve));

  late final _markFade = _seg(0.0, 0.28, Curves.easeOutCubic);
  late final _markScale = _seg(0.0, 0.42, Curves.easeOutBack);
  late final _glowPulse = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: 0.85), weight: 30),
    TweenSequenceItem(tween: Tween(begin: 0.85, end: 1.25), weight: 18),
    TweenSequenceItem(tween: Tween(begin: 1.25, end: 0.9), weight: 22),
    TweenSequenceItem(tween: ConstantTween(0.9), weight: 30),
  ]).animate(_c);
  late final _sweep = _seg(0.36, 0.68, Curves.easeInOut);
  late final _tagline = _seg(0.72, 0.9, Curves.easeOutCubic);
  late final _exit = _seg(0.92, 1.0, Curves.easeInCubic);

  @override
  void initState() {
    super.initState();
    HomeFeed.instance.warmUp();
    _c.forward().whenComplete(_goHome);
  }

  void _goHome() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 650),
      pageBuilder: (_, _, _) => Profiles.askNow
          ? WhoIsWatchingPage(atStart: true, then: () => const AppShell())
          : const AppShell(),
      transitionsBuilder: (_, a, _, child) {
        final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(
              scale: Tween(begin: 1.03, end: 1.0).animate(t), child: child),
        );
      },
    ));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final markSize = (shortest * .34).clamp(140.0, 240.0);
    final wordSize = (markSize * .21).clamp(26.0, 44.0);

    return Scaffold(
      backgroundColor: CineAniPlexColors.bg,
      body: CallbackShortcuts(
        bindings: {
          for (final key in [
            LogicalKeyboardKey.enter,
            LogicalKeyboardKey.numpadEnter,
            LogicalKeyboardKey.select,
            LogicalKeyboardKey.gameButtonA,
            LogicalKeyboardKey.space,
            LogicalKeyboardKey.escape,
            LogicalKeyboardKey.goBack,
            LogicalKeyboardKey.browserBack,
            LogicalKeyboardKey.gameButtonB,
          ])
            SingleActivator(key, includeRepeats: false): _goHome,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _goHome,
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final exit = _exit.value;
                return Opacity(
                  opacity: 1 - exit,
                  child: Transform.scale(
                    scale: 1 + exit * .06,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Opacity(
                            opacity: _markFade.value,
                            child: Transform.translate(
                              offset: Offset(0, 18 * (1 - _markFade.value)),
                              child: Transform.scale(
                                scale: 0.72 + 0.28 * _markScale.value,
                                child: _AnimatedBrandMark(
                                  size: markSize,
                                  glow: _glowPulse.value,
                                  sweep: _sweep.value,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(height: markSize * .14),
                          _RisingWordmark(
                              progress: _c.value, fontSize: wordSize),
                          const SizedBox(height: 14),
                          Opacity(
                            opacity: _tagline.value,
                            child: Transform.translate(
                              offset: Offset(0, 6 * (1 - _tagline.value)),
                              child: const _SpacedText(
                                'STORIES WORTH GETTING LOST IN',
                                spacing: 2.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// New red CineAniPlex mark with a pulsing crimson halo glow and diagonal light sweep.
class _AnimatedBrandMark extends StatelessWidget {
  const _AnimatedBrandMark({
    required this.size,
    required this.glow,
    required this.sweep,
  });

  final double size;
  final double glow;
  final double sweep;

  @override
  Widget build(BuildContext context) {
    Widget mark = Image.asset(
      'assets/brand/cineaniplex_mark.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
    );

    if (sweep > 0 && sweep < 1) {
      mark = ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: const [
            Color(0x00FFFFFF),
            Color(0x66FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: const [.40, .50, .60],
          transform: _Shift(-r.width + sweep * r.width * 3),
        ).createShader(Offset.zero & r.size),
        child: mark,
      );
    }

    return SizedBox.square(
      dimension: size * 1.15,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (glow > 0.02)
            IgnorePointer(
              child: CustomPaint(
                size: Size.square(size * 1.15),
                painter: _CrimsonGlowPainter(intensity: glow),
              ),
            ),
          mark,
        ],
      ),
    );
  }
}

class _CrimsonGlowPainter extends CustomPainter {
  const _CrimsonGlowPainter({required this.intensity});
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width * 0.56;
    final a1 = (0.34 * intensity).clamp(0.0, 0.55);
    final a2 = (0.12 * intensity).clamp(0.0, 0.25);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            const Color(0xFFFF243A).withValues(alpha: a1),
            const Color(0xFFB30E24).withValues(alpha: a2),
            const Color(0x00FF243A),
          ],
          [0.0, 0.48, 1.0],
        ),
    );
  }

  @override
  bool shouldRepaint(_CrimsonGlowPainter old) => old.intensity != intensity;
}

class _Shift extends GradientTransform {
  const _Shift(this.dx);
  final double dx;
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(dx, 0, 0);
}

class _RisingWordmark extends StatelessWidget {
  const _RisingWordmark({required this.progress, required this.fontSize});
  final double progress;
  final double fontSize;

  static const _letters = [
    'C', 'i', 'n', 'e', 'A', 'n', 'i', 'P', 'l', 'e', 'x',
  ];

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < _letters.length; i++)
            Builder(builder: (_) {
              final start = .46 + i * .022;
              final t = Curves.easeOutCubic
                  .transform(((progress - start) / .14).clamp(0.0, 1.0));
              final isAccent = i >= 4 && i <= 6; // "Ani" in CineAniPlex red
              return Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, fontSize * .45 * (1 - t)),
                  child: Text(
                    _letters[i],
                    style: TextStyle(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.4,
                      height: 1,
                      color: isAccent
                          ? const Color(0xFFFF2E43)
                          : CineAniPlexColors.text,
                    ),
                  ),
                ),
              );
            }),
        ],
      );
}

class _SpacedText extends StatelessWidget {
  const _SpacedText(this.text, {required this.spacing});
  final String text;
  final double spacing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: spacing),
        child: Text(
          text,
          style: TextStyle(
            color: CineAniPlexColors.textFaint,
            fontSize: 11.5,
            letterSpacing: spacing,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}
