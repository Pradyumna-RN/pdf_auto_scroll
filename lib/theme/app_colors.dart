import 'package:flutter/material.dart';

/// The whole app is built from three flat colors.
class AppColors {
  const AppColors._();

  static const Color tan = Color(0xFFE6D5B7);
  static const Color navy = Color(0xFF1E223D);
  static const Color orange = Color(0xFFF54F1B);

  // Derived solids for layering (no translucency, no gradients).
  static const Color tanLow = Color(0xFFEFE3C6); // panel on tan
  static const Color tanHigh = Color(0xFFDFD0B0); // chip on tan
  static const Color outlineLight = Color(0xFFC9B98F);
  static const Color onTan = Color(0xFF5A5340); // muted text on tan

  static const Color navyLow = Color(0xFF262C4A); // card on navy
  static const Color navyHigh = Color(0xFF2E3658); // chip on navy
  static const Color outlineDark = Color(0xFF3B4166);
  static const Color tanMuted = Color(0xFFB5AC8F); // muted text on navy
}
