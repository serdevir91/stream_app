import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The Stream App mark. The picture is drawn by `tool/brand.py`.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
        'assets/brand/mark.png',
        width: size,
        height: size,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      );
}

/// Opening screen: the mark slides in as one flow, the studio name below.
/// It covers the home screen, which is already loading behind it.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.child});

  final Widget child;

  /// Completes when the splash above [context] has left the screen; at once
  /// where there is none. Dialogs of the first start wait for it.
  static Future<void> gone(BuildContext context) =>
      context.findAncestorStateOfType<_SplashGateState>()?._gone.future ?? Future.value();

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  final _gone = Completer<void>();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s != AnimationStatus.completed || !mounted) return;
      setState(() => _done = true);
      _gone.complete();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _done) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 0.6;
    }
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    double at(double from, double to, Curve curve) =>
        Interval(from, to, curve: curve).transform(_c.value);
    return Stack(
      children: [
        widget.child,
        if (!_done)
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final flow = at(0, 0.45, Curves.easeOutCubic);
                final name = at(0.25, 0.55, Curves.easeOut);
                return IgnorePointer(
                  child: Opacity(
                    opacity: 1 - at(0.82, 1, Curves.easeIn),
                    child: ColoredBox(
                      color: AppColors.ink,
                      child: Stack(
                        children: [
                          Center(
                            child: ClipRect(
                              clipper: _Reveal(flow),
                              child: Transform.translate(
                                offset: Offset(-36 * (1 - flow), 0),
                                child: const BrandMark(size: 148),
                              ),
                            ),
                          ),
                          Align(
                            alignment: const Alignment(0, 0.86),
                            child: Opacity(
                              opacity: name,
                              child: const Text(
                                'ERDEVIR LABS',
                                style: TextStyle(
                                  fontFamily: AppTheme.font,
                                  color: Color(0xFF9CA4B5),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 4,
                                  decoration: TextDecoration.none,
                                ),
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
      ],
    );
  }
}

class _Reveal extends CustomClipper<Rect> {
  const _Reveal(this.part);

  final double part;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * part, size.height);

  @override
  bool shouldReclip(_Reveal old) => old.part != part;
}
