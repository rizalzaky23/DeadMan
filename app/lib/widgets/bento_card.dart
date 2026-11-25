import 'package:flutter/material.dart';

import '../theme.dart';

// shortcut: Uses translucent glass gradient instead of per-card BackdropFilter to keep scrolling at 60fps.
class BentoCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? borderColor;
  final Color? tintColor;

  const BentoCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.borderColor,
    this.tintColor,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(20);
    final effectiveSurface = tintColor ?? AppTheme.cardSurface;
    final effectiveBorder = borderColor ?? AppTheme.cardBorder;

    final container = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: effectiveSurface.withValues(alpha: 0.78),
        border: Border.all(color: effectiveBorder, width: 1),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.045),
            effectiveSurface.withValues(alpha: 0.78),
            Colors.black.withValues(alpha: 0.14),
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: padding,
        child: child,
      ),
    );

    if (onTap == null) return container;

    return Material(
      color: Colors.transparent,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        splashColor: AppTheme.accentBlue.withValues(alpha: 0.12),
        highlightColor: Colors.white.withValues(alpha: 0.04),
        child: container,
      ),
    );
  }
}
