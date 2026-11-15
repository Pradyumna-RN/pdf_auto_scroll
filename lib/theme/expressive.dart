import 'package:flutter/material.dart';

/// Shared Material 3 Expressive tokens.
///
/// Expressive uses larger, softer geometry (superellipse corners), heavier
/// type and springy motion. Depth comes from palette-tinted soft shadows and
/// tonal gradients, both kept in the same three-color family.
abstract final class Expressive {
  static const double radiusSmall = 16;
  static const double radiusMedium = 24;
  static const double radiusLarge = 32;
  static const double radiusXLarge = 40;

  /// The expressive squircle used by cards, sheets and buttons.
  static RoundedSuperellipseBorder shape(
    double radius, {
    BorderSide side = BorderSide.none,
  }) => RoundedSuperellipseBorder(
    side: side,
    borderRadius: BorderRadius.circular(radius),
  );

  /// A soft, tinted depth shadow for floating surfaces (never a hard drop
  /// shadow). Pass the palette's dark color so the shadow belongs to the theme.
  static List<BoxShadow> shadow(
    Color tint, {
    double alpha = 0.18,
    double blur = 30,
    double y = 14,
    double spread = -8,
  }) => <BoxShadow>[
    BoxShadow(
      color: tint.withValues(alpha: alpha),
      blurRadius: blur,
      offset: Offset(0, y),
      spreadRadius: spread,
    ),
  ];

  /// Two-layer shadow: a wide ambient wash plus a tight contact edge.
  static List<BoxShadow> floatingShadow(
    Color tint, {
    double alpha = 0.2,
    double blur = 36,
    double y = 18,
  }) => <BoxShadow>[
    BoxShadow(
      color: tint.withValues(alpha: alpha),
      blurRadius: blur,
      offset: Offset(0, y),
      spreadRadius: -10,
    ),
    BoxShadow(
      color: tint.withValues(alpha: alpha * 0.4),
      blurRadius: 8,
      offset: const Offset(0, 2),
      spreadRadius: -2,
    ),
  ];

  // Motion tokens (M3 expressive: emphasize arrival, leave quickly).
  static const Curve enter = Easing.emphasizedDecelerate;
  static const Curve exit = Easing.emphasizedAccelerate;
  static const Curve press = Easing.standardAccelerate;
  static const Curve settle = Easing.emphasizedDecelerate;
  static const Duration enterDuration = Durations.medium3;
  static const Duration exitDuration = Durations.short4;
  static const Duration pressDuration = Durations.short3;
  static const Duration settleDuration = Durations.medium2;
}
