import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'providers/pdf_viewer_provider.dart';
import 'screens/home_screen.dart';
import 'theme/palette.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => PdfViewerProvider()..initialize(),
        ),
        ChangeNotifierProvider(create: (_) => PaletteController()..load()),
      ],
      child: const AutoScrollApp(),
    ),
  );
}

ThemeData appTheme(Brightness brightness, Palette palette) {
  final isDark = brightness == Brightness.dark;

  final scheme =
      ColorScheme.fromSeed(
        seedColor: palette.amber,
        brightness: brightness,
      ).copyWith(
        primary: palette.amber,
        onPrimary: palette.navy,
        secondary: isDark ? palette.tan : palette.navy,
        onSecondary: isDark ? palette.navy : palette.tan,
        tertiary: isDark ? palette.tan : palette.navy,
        onTertiary: isDark ? palette.navy : palette.tan,
        surface: isDark ? palette.navy : palette.tan,
        surfaceContainerLowest: isDark
            ? palette.surfaceLowest
            : palette.cardWhite,
        surfaceContainerLow: isDark ? palette.navyLow : palette.cardWhite,
        surfaceContainer: isDark ? palette.navyLow : palette.tanLow,
        surfaceContainerHigh: isDark ? palette.navyLow : palette.tanLow,
        surfaceContainerHighest: isDark ? palette.navyHigh : palette.tanHigh,
        onSurface: isDark ? palette.tan : palette.navy,
        onSurfaceVariant: isDark ? palette.tanMuted : palette.onTan,
        outline: isDark ? palette.outlineDark : palette.outlineLight,
        outlineVariant: isDark ? palette.outlineDark : palette.tanHigh,
        inverseSurface: isDark ? palette.tan : palette.navy,
        onInverseSurface: isDark ? palette.navy : palette.tan,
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
    return Consumer<PaletteController>(
      builder: (context, controller, _) {
        final palette = controller.palette;
        return MaterialApp(
          title: 'Autoscroll PDF',
          debugShowCheckedModeBanner: false,
          theme: appTheme(Brightness.light, palette),
          darkTheme: appTheme(Brightness.dark, palette),
          themeMode: ThemeMode.system,
          // Paint the system bars with the active surface colour.
          builder: (context, child) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final overlay = SystemUiOverlayStyle(
              statusBarColor: isDark ? palette.navy : palette.tan,
              systemNavigationBarColor: isDark ? palette.navy : palette.tan,
              statusBarIconBrightness: isDark
                  ? Brightness.light
                  : Brightness.dark,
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
      },
    );
  }
}
