import 'package:flutter/material.dart';

import '../../../core/theme/wl_tokens.dart';

/// App mark from the Login artboard: teal rounded square, white cross, and
/// the transfer line (A → B) cut through the cross. Drawn, so it needs no
/// asset and works offline.
class WardlineLogo extends StatelessWidget {
  const WardlineLogo({this.size = 72, super.key});

  final double size;

  @override
  Widget build(BuildContext context) {
    final c = WlTokens.of(context).colors;
    return Semantics(
      image: true,
      label: 'Wardline',
      child: CustomPaint(
        size: Size.square(size),
        painter: WardlineLogoPainter(fill: c.primary, mark: c.onPrimary),
      ),
    );
  }
}

/// Also renders the launcher icons (tool/app_icon/): square for iOS (the
/// system rounds the corners), and the mark alone on a transparent canvas for
/// the Android adaptive icon.
class WardlineLogoPainter extends CustomPainter {
  WardlineLogoPainter({
    required this.fill,
    required this.mark,
    this.cornerRadius = 27,
    this.background = true,
    this.markScale = 1,
  });

  final Color fill;
  final Color mark;

  /// In the 120 × 120 artboard units.
  final double cornerRadius;

  /// False: no square, and the line through the cross is cut out to
  /// transparent instead of painted in [fill].
  final bool background;

  /// Scales the cross, line and dots around the centre.
  final double markScale;

  @override
  void paint(Canvas canvas, Size size) {
    // Artboard viewBox is 120 × 120.
    canvas.scale(size.width / 120, size.height / 120);
    const full = Rect.fromLTWH(0, 0, 120, 120);
    if (background) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(full, Radius.circular(cornerRadius)),
        Paint()..color = fill,
      );
    } else {
      canvas.saveLayer(full, Paint());
    }
    canvas
      ..translate(60, 60)
      ..scale(markScale)
      ..translate(-60, -60);
    final cross = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(48, 26, 24, 68),
          const Radius.circular(6),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(26, 48, 68, 24),
          const Radius.circular(6),
        ),
      );
    final line = Path()
      ..moveTo(20, 84)
      ..lineTo(40, 84)
      ..lineTo(80, 36)
      ..lineTo(100, 36);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(cross, Paint()..color = mark);
    // Inside the cross the line is cut out (brand colour) ...
    canvas
      ..save()
      ..clipPath(cross)
      ..drawPath(
        line,
        background
            ? (stroke..color = fill)
            : (stroke..blendMode = BlendMode.clear),
      )
      ..restore();
    stroke.blendMode = BlendMode.srcOver;
    // ... outside it, the line is white.
    canvas
      ..save()
      ..clipPath(
        Path.combine(PathOperation.difference, Path()..addRect(full), cross),
      )
      ..drawPath(line, stroke..color = mark)
      ..restore();
    final dot = Paint()..color = mark;
    canvas
      ..drawCircle(const Offset(20, 84), 6, dot)
      ..drawCircle(const Offset(100, 36), 6, dot);
    if (!background) canvas.restore();
  }

  @override
  bool shouldRepaint(WardlineLogoPainter old) =>
      old.fill != fill ||
      old.mark != mark ||
      old.cornerRadius != cornerRadius ||
      old.background != background ||
      old.markScale != markScale;
}
