import 'package:flutter/material.dart';
import 'app_colors.dart';

class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 48;
}

class AppRadius {
  AppRadius._();

  static const double sm = 16;
  static const double md = 22;
  static const double lg = 28;
  static const double xl = 32;
  static const double pill = 999;

  static const BorderRadius smRadius = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdRadius = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgRadius = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlRadius = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius pillRadius = BorderRadius.all(Radius.circular(pill));
}

class AppIconSize {
  AppIconSize._();

  static const double sm = 16;
  static const double md = 20;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 40;
}

class AppElevation {
  AppElevation._();

  // Two opposing soft shadows create the raised, tactile clay surface.
  static const List<BoxShadow> darkCard = [
    BoxShadow(
      color: Color(0x1FFFFFFF),
      blurRadius: 10,
      offset: Offset(-4, -4),
    ),
    BoxShadow(
      color: Color(0x99000000),
      blurRadius: 18,
      offset: Offset(6, 7),
    ),
  ];

  static const List<BoxShadow> darkRaised = [
    BoxShadow(
      color: Color(0x26FFFFFF),
      blurRadius: 13,
      offset: Offset(-5, -5),
    ),
    BoxShadow(
      color: Color(0xB3000000),
      blurRadius: 25,
      offset: Offset(8, 9),
    ),
  ];

  static const List<BoxShadow> lightCard = [
    BoxShadow(
      color: Color(0xFFFFFFFF),
      blurRadius: 11,
      offset: Offset(-4, -4),
    ),
    BoxShadow(
      color: Color(0x2B77718C),
      blurRadius: 17,
      offset: Offset(6, 7),
    ),
  ];

  static const List<BoxShadow> lightRaised = [
    BoxShadow(
      color: Color(0xFFFFFFFF),
      blurRadius: 14,
      offset: Offset(-5, -5),
    ),
    BoxShadow(
      color: Color(0x38736D87),
      blurRadius: 24,
      offset: Offset(8, 9),
    ),
  ];

  // Backwards-compatible aliases for existing widgets.
  static const List<BoxShadow> card = lightCard;
  static const List<BoxShadow> raised = lightRaised;

  static const List<BoxShadow> darkAccentGlow = [
    BoxShadow(
      color: Color(0x40D4AF37),
      blurRadius: 18,
      offset: Offset(0, 5),
    ),
  ];

  static const List<BoxShadow> lightAccentGlow = [
    BoxShadow(
      color: Color(0x35B28F31),
      blurRadius: 17,
      offset: Offset(0, 5),
    ),
  ];

  static const List<BoxShadow> accentGlow = lightAccentGlow;
}
