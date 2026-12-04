import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  // ProSN brand accent stays gold; the surrounding surfaces carry the clay look.
  static const Color accent = Color(0xFFD4AF37);
  static const Color accentMuted = Color(0xFF9C7F2B);
  static const Color accentSoft = Color(0x33D4AF37);
  static const List<Color> accentGradient = [
    Color(0xFFF4D976),
    Color(0xFFD4AF37),
    Color(0xFF9C7F2B),
  ];

  // Dark clay: preserve the requested pure-black canvas while lifting cards
  // and controls onto soft graphite surfaces.
  static const Color background = Color(0xFF000000);
  static const Color surface = Color(0xFF171820);
  static const Color surfaceElevated = Color(0xFF222431);
  static const Color surfaceHighlight = Color(0xFF2C2F3D);
  static const Color divider = Color(0xFF303240);
  static const Color border = Color(0xFF383B4B);

  // Light clay: a soft lavender base with warm, raised porcelain surfaces.
  static const Color backgroundLight = Color(0xFFEAE7F1);
  static const Color surfaceLight = Color(0xFFF2EFF8);
  static const Color surfaceElevatedLight = Color(0xFFFBF9FF);
  static const Color surfaceHighlightLight = Color(0xFFE5E0EE);
  static const Color dividerLight = Color(0xFFDAD5E4);
  static const Color borderLight = Color(0xFFFFFDFF);

  static const Color textPrimary = Color(0xFFF5F3FA);
  static const Color textSecondary = Color(0xFFC4C1D0);
  static const Color textTertiary = Color(0xFF9693A5);
  static const Color textDisabled = Color(0xFF626171);
  static const Color textOnAccent = Color(0xFF211A08);

  static const Color textPrimaryLight = Color(0xFF353243);
  static const Color textSecondaryLight = Color(0xFF706B80);
  static const Color textTertiaryLight = Color(0xFF9994A7);
  static const Color textDisabledLight = Color(0xFFB8B3C2);

  static const Color success = Color(0xFF36B879);
  static const Color successSoft = Color(0x3336B879);
  static const Color warning = Color(0xFFE6A23C);
  static const Color warningSoft = Color(0x33E6A23C);
  static const Color error = Color(0xFFE45B68);
  static const Color errorSoft = Color(0x33E45B68);
  static const Color info = Color(0xFF6C9FE8);
  static const Color infoSoft = Color(0x336C9FE8);

  static const Color overlay = Color(0x99000000);
  static const Color shimmerBase = Color(0xFF20212B);
  static const Color shimmerHighlight = Color(0xFF303242);
  static const Color shimmerBaseLight = Color(0xFFE4E0EC);
  static const Color shimmerHighlightLight = Color(0xFFFAF8FF);
  static const Color shadow = Color(0x77000000);
  static const Color transparent = Colors.transparent;

  static const Color verified = Color(0xFF6C9FE8);
  static const Color online = Color(0xFF36B879);

  static const Color silver = Color(0xFFC0C8D6);
  static const Color bronze = Color(0xFFCD8A5A);
}
