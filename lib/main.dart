import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'providers/pdf_viewer_provider.dart';
import 'screens/home_screen.dart';
import 'theme/app_colors.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ChangeNotifierProvider(
      create: (_) => PdfViewerProvider()..initialize(),
      child: const AutoScrollApp(),
    ),
  );
}

ThemeData appTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;

  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.amber,
        brightness: brightness,
      ).copyWith(
        primary: AppColors.amber,
        onPrimary: AppColors.navy,
        secondary: isDark ? AppColors.tan : AppColors.navy,
        onSecondary: isDark ? AppColors.navy : AppColors.tan,
        tertiary: isDark ? AppColors.tan : AppColors.navy,
        onTertiary: isDark ? AppColors.navy : AppColors.tan,
        surface: isDark ? AppColors.navy : AppColors.tan,
        surfaceContainerLowest: isDark
            ? const Color(0xFF171B33)
            : const Color(0xFFFFFDF7),
        surfaceContainerLow: isDark
            ? AppColors.navyLow
            : const Color(0xFFFFFDF7),
        surfaceContainer: isDark ? AppColors.navyLow : AppColors.tanLow,
        surfaceContainerHigh: isDark ? AppColors.navyLow : AppColors.tanLow,
        surfaceContainerHighest: isDark
            ? AppColors.navyHigh
            : AppColors.tanHigh,
        onSurface: isDark ? AppColors.tan : AppColors.navy,
        onSurfaceVariant: isDark ? AppColors.tanMuted : AppColors.onTan,
        outline: isDark ? AppColors.outlineDark : AppColors.outlineLight,
        outlineVariant: isDark ? AppColors.outlineDark : AppColors.tanHigh,
        inverseSurface: isDark ? AppColors.tan : AppColors.navy,
        onInverseSurface: isDark ? AppColors.navy : AppColors.tan,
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
      // Paint the system bars with the active surface colour.
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final overlay = SystemUiOverlayStyle(
          statusBarColor: isDark ? AppColors.navy : AppColors.tan,
          systemNavigationBarColor: isDark ? AppColors.navy : AppColors.tan,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarIconBrightness: isDark
              ? Brightness.light
              : Brightness.dark,
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay,
          child: child!,
        );
      },
      home: const HomeScreen(),
    );
  }
}
