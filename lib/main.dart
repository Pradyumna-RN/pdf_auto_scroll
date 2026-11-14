import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'providers/pdf_viewer_provider.dart';
import 'screens/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => PdfViewerProvider()..initialize(),
      child: const AutoScrollApp(),
    ),
  );
}

/// A flat, high-chroma palette: solid fills only, no shadows and no gradients.
class AppColors {
  const AppColors._();

  static const Color indigo = Color(0xFF5B4BFF);
  static const Color indigoBright = Color(0xFF9C8CFF);
  static const Color pink = Color(0xFFFF3D8B);
  static const Color cyan = Color(0xFF00C2FF);

  static const Color lightSurface = Color(0xFFF7F5FF);
  static const Color lightPanel = Color(0xFFEDE9FF);
  static const Color lightChip = Color(0xFFDCD5FF);

  static const Color darkSurface = Color(0xFF0B0A14);
  static const Color darkPanel = Color(0xFF1B1733);
  static const Color darkChip = Color(0xFF2E2760);
}

ThemeData appTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;

  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.indigo,
        brightness: brightness,
      ).copyWith(
        primary: isDark ? AppColors.indigoBright : AppColors.indigo,
        onPrimary: isDark ? const Color(0xFF120A45) : Colors.white,
        secondary: isDark ? const Color(0xFFFF6FA8) : AppColors.pink,
        onSecondary: Colors.white,
        tertiary: isDark ? const Color(0xFF5FE0FF) : const Color(0xFF0089C7),
        onTertiary: Colors.white,
        surface: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        surfaceContainerLowest: isDark ? const Color(0xFF100D1F) : Colors.white,
        surfaceContainerLow: isDark ? AppColors.darkPanel : Colors.white,
        surfaceContainer: isDark
            ? const Color(0xFF221C3E)
            : AppColors.lightPanel,
        surfaceContainerHigh: isDark
            ? AppColors.darkPanel
            : AppColors.lightPanel,
        surfaceContainerHighest: isDark
            ? AppColors.darkChip
            : AppColors.lightChip,
        onSurface: isDark ? const Color(0xFFF5F2FF) : const Color(0xFF14102E),
        onSurfaceVariant: isDark
            ? const Color(0xFFB3ACD6)
            : const Color(0xFF5F5885),
        outline: isDark ? const Color(0xFF4A4278) : const Color(0xFFB9B2E6),
        outlineVariant: isDark
            ? const Color(0xFF2E2760)
            : const Color(0xFFD8D2F4),
        inverseSurface: isDark ? const Color(0xFFF5F2FF) : AppColors.darkPanel,
        onInverseSurface: isDark ? const Color(0xFF14102E) : Colors.white,
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    // Flat: no ripples, no elevation tints, no surface gradients.
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.28),
      selectionHandleColor: scheme.primary,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      trackShape: const RoundedRectSliderTrackShape(),
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.primary.withValues(alpha: 0.18),
      thumbColor: Colors.white,
      overlayShape: SliderComponentShape.noOverlay,
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 10,
        elevation: 0,
        pressedElevation: 0,
      ),
      tickMarkShape: SliderTickMarkShape.noTickMark,
      showValueIndicator: ShowValueIndicator.never,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      modalBackgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
  );
}

class AutoScrollApp extends StatelessWidget {
  const AutoScrollApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Autoscroll PDF',
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomeScreen(),
    );
  }
}
