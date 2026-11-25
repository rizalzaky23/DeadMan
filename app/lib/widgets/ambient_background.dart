import 'package:flutter/material.dart';

import '../theme.dart';

class AmbientBackground extends StatelessWidget {
  final bool isOffline;
  final Widget child;

  const AmbientBackground({
    super.key,
    required this.isOffline,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final targetBottomColor = isOffline ? AppTheme.offlineRed : AppTheme.glowOrange;
    final bottomAlpha = isOffline ? 0.34 : 0.22;

    return Stack(
      children: [
        const Positioned.fill(
          child: ColoredBox(color: AppTheme.bgMidnight),
        ),
        Positioned.fill(
          child: TweenAnimationBuilder<Color?>(
            duration: const Duration(milliseconds: 550),
            tween: ColorTween(begin: AppTheme.glowOrange, end: targetBottomColor),
            builder: (context, animatedColor, _) {
              return CustomPaint(
                painter: _AmbientGlowPainter(
                  topLeftColor: AppTheme.glowBlue.withValues(alpha: 0.25),
                  bottomRightColor: (animatedColor ?? targetBottomColor).withValues(alpha: bottomAlpha),
                ),
              );
            },
          ),
        ),
        child,
      ],
    );
  }
}

class _AmbientGlowPainter extends CustomPainter {
  final Color topLeftColor;
  final Color bottomRightColor;

  _AmbientGlowPainter({
    required this.topLeftColor,
    required this.bottomRightColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final topLeftRect = Rect.fromCircle(
      center: Offset(size.width * 0.14, size.height * 0.12),
      radius: size.width * 0.75,
    );
    final topLeftPaint = Paint()
      ..shader = RadialGradient(
        colors: [topLeftColor, topLeftColor.withValues(alpha: 0.0)],
      ).createShader(topLeftRect);
    canvas.drawRect(Offset.zero & size, topLeftPaint);

    final bottomRightRect = Rect.fromCircle(
      center: Offset(size.width * 0.88, size.height * 0.72),
      radius: size.width * 0.82,
    );
    final bottomRightPaint = Paint()
      ..shader = RadialGradient(
        colors: [bottomRightColor, bottomRightColor.withValues(alpha: 0.0)],
      ).createShader(bottomRightRect);
    canvas.drawRect(Offset.zero & size, bottomRightPaint);
  }

  @override
  bool shouldRepaint(covariant _AmbientGlowPainter oldDelegate) {
    return oldDelegate.topLeftColor != topLeftColor ||
        oldDelegate.bottomRightColor != bottomRightColor;
  }
}
