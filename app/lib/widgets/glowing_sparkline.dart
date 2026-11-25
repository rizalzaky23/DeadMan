import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../theme.dart';

class GlowingSparkline extends StatelessWidget {
  final List<double> values;
  final double height;
  final bool isWave;
  final bool showDots;
  final Color primaryColor;
  final Color secondaryColor;

  const GlowingSparkline({
    super.key,
    required this.values,
    this.height = 56,
    this.isWave = false,
    this.showDots = true,
    this.primaryColor = AppTheme.accentBlue,
    this.secondaryColor = AppTheme.glowOrange,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparklinePainter(
          values: values.isEmpty ? const [20, 24, 21, 27, 23] : values,
          isWave: isWave,
          showDots: showDots,
          primaryColor: primaryColor,
          secondaryColor: secondaryColor,
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final bool isWave;
  final bool showDots;
  final Color primaryColor;
  final Color secondaryColor;

  _SparklinePainter({
    required this.values,
    required this.isWave,
    required this.showDots,
    required this.primaryColor,
    required this.secondaryColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width <= 0 || size.height <= 0) return;

    final minVal = values.reduce(math.min);
    final maxVal = values.reduce(math.max);
    final span = math.max(maxVal - minVal, 1.0);

    const topPad = 8.0;
    const bottomPad = 8.0;
    final usableHeight = math.max(size.height - topPad - bottomPad, 4.0);

    final pts = <Offset>[];
    for (var i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final normalized = (values[i] - minVal) / span;
      final y = topPad + (1.0 - normalized) * usableHeight;
      pts.add(Offset(x, y));
    }

    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = pts[i];
      final p1 = pts[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      path.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(path)
      ..lineTo(pts.last.dx, size.height)
      ..lineTo(pts.first.dx, size.height)
      ..close();

    final rect = Offset.zero & size;
    final lineGradient = isWave
        ? LinearGradient(
            colors: [
              primaryColor.withValues(alpha: 0.7),
              AppTheme.accentCobalt,
              AppTheme.accentPurple,
              secondaryColor,
            ],
          ).createShader(rect)
        : LinearGradient(
            colors: [
              primaryColor.withValues(alpha: 0.55),
              primaryColor,
              AppTheme.accentCobalt,
            ],
          ).createShader(rect);

    final areaPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          primaryColor.withValues(alpha: isWave ? 0.18 : 0.24),
          primaryColor.withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawPath(fillPath, areaPaint);

    final glowPaint = Paint()
      ..shader = lineGradient
      ..style = PaintingStyle.stroke
      ..strokeWidth = isWave ? 5.5 : 4.5
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawPath(path, glowPaint);

    final strokePaint = Paint()
      ..shader = lineGradient
      ..style = PaintingStyle.stroke
      ..strokeWidth = isWave ? 2.4 : 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, strokePaint);

    if (showDots && !isWave) {
      final dotGlow = Paint()
        ..color = primaryColor.withValues(alpha: 0.65)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      final dotFill = Paint()..color = Colors.white.withValues(alpha: 0.9);
      for (var i = 0; i < pts.length; i++) {
        if (i.isEven || i == pts.length - 1) {
          canvas.drawCircle(pts[i], 3.4, dotGlow);
          canvas.drawCircle(pts[i], 1.8, dotFill);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.values != values ||
        oldDelegate.isWave != isWave ||
        oldDelegate.primaryColor != primaryColor;
  }
}
