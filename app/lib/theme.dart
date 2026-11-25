import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  static const Color bgMidnight = Color(0xFF080B14);
  static const Color cardSurface = Color(0xFF111625);
  static const Color cardBorder = Color(0x14FFFFFF); // rgba(255,255,255,0.08)

  static const Color glowBlue = Color(0xFF1D4ED8);
  static const Color accentBlue = Color(0xFF38BDF8);
  static const Color accentCobalt = Color(0xFF3B82F6);
  static const Color accentPurple = Color(0xFF8B5CF6);
  static const Color glowOrange = Color(0xFFEA580C);
  static const Color warningAmber = Color(0xFFF59E0B);
  static const Color offlineRed = Color(0xFFDC2626);
  static const Color onlineGreen = Color(0xFF22C55E);

  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  static ThemeData get darkTheme {
    final base = ThemeData.dark(useMaterial3: true);
    final textTheme = GoogleFonts.plusJakartaSansTextTheme(base.textTheme).apply(
      bodyColor: textPrimary,
      displayColor: textPrimary,
    );

    return base.copyWith(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bgMidnight,
      colorScheme: const ColorScheme.dark(
        surface: cardSurface,
        primary: accentCobalt,
        secondary: accentPurple,
        error: offlineRed,
      ),
      textTheme: textTheme,
      cardTheme: CardThemeData(
        color: cardSurface.withValues(alpha: 0.78),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: cardBorder, width: 1),
        ),
      ),
      dividerColor: cardBorder,
    );
  }

  static TextStyle tabularStyle({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w600,
    Color color = textPrimary,
    double? height,
    double? letterSpacing,
  }) {
    return GoogleFonts.plusJakartaSans(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle monoStyle({
    double fontSize = 12,
    Color color = textSecondary,
  }) {
    return GoogleFonts.jetBrainsMono(
      fontSize: fontSize,
      color: color,
      height: 1.45,
    );
  }
}
