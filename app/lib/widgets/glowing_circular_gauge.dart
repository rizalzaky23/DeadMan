import 'dart:math' as math;
import 'package:flutter/material.dart';

class GlowingCircularGauge extends StatelessWidget {
  final double progress; // 0.0 to 1.0
  final double size;
  final double strokeWidth;
  final List<Color> gradientColors;
  final Color glowColor;
  final Widget center;

  const GlowingCircularGauge({
    super.key,
    required this.progress,
    this.size = 104,
    this.strokeWidth = 9,
    required this.gradientColors,
    required this.glowColor,
    required this.center,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _CircularGaugePainter(
          progress: progress.clamp(0.0, 1.0),
          strokeWidth: strokeWidth,
          gradientColors: gradientColors,
          glowColor: glowColor,
        ),
        child: Center(child: center),
      ),
    );
  }
}

class _CircularGaugePainter extends CustomPainter {
  final double progress;
  final double strokeWidth;
  final List<Color> gradientColors;
  final Color glowColor;

  _CircularGaugePainter({
    required this.progress,
    required this.strokeWidth,
    required this.gradientColors,
    required this.glowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0.001) return;

    const startAngle = -math.pi / 2;
    final sweepAngle = 2 * math.pi * progress;

    final glowPaint = Paint()
      ..color = glowColor.withValues(alpha: 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth + 3
      ..strokeCap = StrokeCap.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawArc(rect, startAngle, sweepAngle, false, glowPaint);

    final sweepShader = SweepGradient(
      startAngle: 0,
      endAngle: 2 * math.pi,
      colors: [...gradientColors, gradientColors.first],
      transform: const GradientRotation(-math.pi / 2),
    ).createShader(rect);

    final arcPaint = Paint()
      ..shader = sweepShader
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, startAngle, sweepAngle, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _CircularGaugePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.glowColor != glowColor ||
        oldDelegate.gradientColors != gradientColors;
  }
}
