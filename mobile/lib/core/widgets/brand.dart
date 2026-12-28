import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// Fitnest brand mark: a dumbbell with a heartbeat line. Same geometry as the launcher icon
/// (tool/generate_icons.py). [progress] animates it: plates slide onto the bar, then the pulse draws.
class FnMarkPainter extends CustomPainter {
  FnMarkPainter({this.progress = 1, this.color = FnColors.lime});

  final double progress;
  final Color color;

  static double _seg(double t, double a, double b) =>
      ((t - a) / (b - a)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final cx = w / 2;
    final cy = size.height * 0.42;
    final paint = Paint()..color = color;
    final half = w / 2;
    final barH = w * 0.085;
    final innerW = w * 0.11, innerH = w * 0.46;
    final outerW = w * 0.085, outerH = w * 0.30;
    final gap = w * 0.02;
    final r = Radius.circular(w * 0.03);

    // Bar grows from the centre.
    final bar = Curves.easeOutCubic.transform(_seg(progress, 0.0, 0.35));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset(cx, cy), width: w * 0.70 * bar, height: barH),
          Radius.circular(barH / 2)),
      paint,
    );
    // Plates slide in from the sides.
    final plates = Curves.easeOutBack.transform(_seg(progress, 0.2, 0.65));
    for (final side in [-1.0, 1.0]) {
      final slide = (1 - plates) * w * 0.35 * side;
      final xIn = cx + side * (half * 0.62) + slide;
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(xIn, cy), width: innerW, height: innerH),
              r),
          paint);
      final xOut = xIn + side * (innerW / 2 + gap + outerW / 2);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(xOut, cy), width: outerW, height: outerH),
              r),
          paint..color = color.withValues(alpha: plates.clamp(0.0, 1.0)));
      paint.color = color;
    }
    // Heartbeat draws left to right.
    final beat = _seg(progress, 0.55, 1.0);
    if (beat > 0) {
      const pts = [
        Offset(-0.5, 0),
        Offset(-0.16, 0),
        Offset(-0.08, -0.10),
        Offset(0.0, 0.12),
        Offset(0.08, -0.05),
        Offset(0.14, 0),
        Offset(0.5, 0),
      ];
      final pw = w * 0.62;
      final py = cy + w * 0.36;
      final path = Path()
        ..moveTo(cx + pts.first.dx * pw, py + pts.first.dy * pw);
      for (final p in pts.skip(1)) {
        path.lineTo(cx + p.dx * pw, py + p.dy * pw);
      }
      final metric = path.computeMetrics().first;
      canvas.drawPath(
        metric.extractPath(0, metric.length * Curves.easeInOut.transform(beat)),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.045
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(FnMarkPainter old) =>
      old.progress != progress || old.color != color;
}

/// Static brand mark in a rounded ink tile (app bars, auth screens).
class FnLogo extends StatelessWidget {
  const FnLogo({super.key, this.size = 40, this.dark = true});

  final double size;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: dark ? FnColors.ink : FnColors.lime,
          borderRadius: BorderRadius.circular(size * 0.26),
        ),
        padding: EdgeInsets.all(size * 0.16),
        child: CustomPaint(
            painter: FnMarkPainter(color: dark ? FnColors.lime : FnColors.ink)),
      );
}

/// Animated splash content: glow, mark building itself, wordmark and tagline.
class AnimatedBrand extends StatefulWidget {
  const AnimatedBrand(
      {super.key, required this.name, this.tagline = 'Train. Track. Grow.'});

  final String name;
  final String tagline;

  @override
  State<AnimatedBrand> createState() => _AnimatedBrandState();
}

class _AnimatedBrandState extends State<AnimatedBrand>
    with TickerProviderStateMixin {
  late final AnimationController _build = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..forward();
  late final AnimationController _glow = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2200))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _build.dispose();
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_build, _glow]),
      builder: (context, _) {
        final t = _build.value;
        final text =
            Curves.easeOutCubic.transform(((t - 0.55) / 0.45).clamp(0.0, 1.0));
        final glow = 0.55 + 0.45 * math.sin(_glow.value * math.pi);
        return Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 132,
            height: 132,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                FnColors.lime.withValues(alpha: 0.22 * glow * t),
                FnColors.lime.withValues(alpha: 0),
              ]),
            ),
            alignment: Alignment.center,
            child: SizedBox(
                width: 92,
                height: 92,
                child: CustomPaint(painter: FnMarkPainter(progress: t))),
          ),
          const SizedBox(height: FnSpace.lg),
          Opacity(
            opacity: text,
            child: Transform.translate(
              offset: Offset(0, 14 * (1 - text)),
              child: Column(children: [
                Text(widget.name,
                    style: const TextStyle(
                        color: FnColors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5)),
                const SizedBox(height: 6),
                Text(widget.tagline.toUpperCase(),
                    style: TextStyle(
                        color: FnColors.lime.withValues(alpha: 0.85),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 3)),
              ]),
            ),
          ),
        ]);
      },
    );
  }
}
