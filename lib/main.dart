import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'providers/pdf_viewer_provider.dart';
import 'screens/home_screen.dart';
import 'theme/expressive.dart';
import 'theme/palette.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Opt into edge-to-edge so Flutter reports the system bar insets to us.
  // Otherwise Android fills the status bar from XML and our overlay is never
  // shown.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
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

  // The expressive variant gives the seed room to breathe through the tonal
  // roles; the three brand colors then override every role the app draws.
  final scheme =
      ColorScheme.fromSeed(
        seedColor: palette.amber,
        brightness: brightness,
        dynamicSchemeVariant: DynamicSchemeVariant.expressive,
      ).copyWith(
        primary: palette.amber,
        onPrimary: palette.navy,
        primaryContainer: isDark
            ? Color.lerp(palette.amber, palette.navy, 0.35)
            : Color.lerp(palette.amber, palette.tan, 0.45),
        onPrimaryContainer: isDark ? palette.tan : palette.navy,
        secondary: isDark ? palette.tan : palette.navy,
        onSecondary: isDark ? palette.navy : palette.tan,
        secondaryContainer: isDark ? palette.navyHigh : palette.navy,
        onSecondaryContainer: palette.tan,
        tertiary: isDark ? palette.amber : palette.navy,
        onTertiary: palette.navy,
        tertiaryContainer: isDark ? palette.navyHigh : palette.tanHigh,
        onTertiaryContainer: isDark ? palette.tan : palette.navy,
        surface: isDark ? palette.navy : palette.tan,
        surfaceDim: isDark ? palette.surfaceLowest : palette.tanHigh,
        surfaceBright: isDark ? palette.navyHigh : palette.cardWhite,
        surfaceContainerLowest: isDark
            ? palette.surfaceLowest
            : palette.cardWhite,
        surfaceContainerLow: isDark ? palette.navyLow : palette.cardWhite,
        surfaceContainer: isDark ? palette.navyLow : palette.tanLow,
        surfaceContainerHigh: isDark ? palette.navyHigh : palette.tanLow,
        surfaceContainerHighest: isDark ? palette.navyHigh : palette.tanHigh,
        onSurface: isDark ? palette.tan : palette.navy,
        onSurfaceVariant: isDark ? palette.tanMuted : palette.onTan,
        outline: isDark ? palette.outlineDark : palette.outlineLight,
        outlineVariant: isDark
            ? Color.lerp(palette.navy, palette.tan, 0.22)
            : palette.tanHigh,
        inverseSurface: isDark ? palette.tan : palette.navy,
        onInverseSurface: isDark ? palette.navy : palette.tan,
        inversePrimary: isDark ? palette.navy : palette.amber,
      );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    // Flat: no ripples, no elevation tints, no surface gradients.
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.28),
      selectionHandleColor: scheme.primary,
    ),
    // M3 Expressive page transition: the incoming page fades forwards while
    // the outgoing one parallax-slides away.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    sliderTheme: SliderThemeData(
      // The post-2023 slider is the expressive shape: a thick track with a
      // gap and a tall handle, instead of the thin 2021 line.
      // ignore: deprecated_member_use
      year2023: false,
      trackHeight: 14,
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.primary.withValues(alpha: 0.18),
      thumbColor: scheme.primary,
      overlayShape: SliderComponentShape.noOverlay,
      tickMarkShape: SliderTickMarkShape.noTickMark,
      showValueIndicator: ShowValueIndicator.never,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withValues(alpha: 0.14),
      circularTrackColor: scheme.primary.withValues(alpha: 0.14),
      linearMinHeight: 6,
      // ignore: deprecated_member_use
      year2023: false,
      trackGap: 4,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: Expressive.shape(Expressive.radiusLarge),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 22,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.4,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(
        color: scheme.onInverseSurface,
        fontWeight: FontWeight.w600,
      ),
      elevation: 0,
      shape: Expressive.shape(Expressive.radiusSmall),
      insetPadding: const EdgeInsets.all(16),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: Expressive.shape(Expressive.radiusXLarge),
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 24,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.4,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      modalBackgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(12),
      ),
      textStyle: TextStyle(
        color: scheme.onInverseSurface,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      labelStyle: TextStyle(
        color: scheme.onSurfaceVariant,
        fontWeight: FontWeight.w600,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return scheme.onSurface.withValues(alpha: 0.12);
          }
          return scheme.primary;
        }),
        foregroundColor: WidgetStatePropertyAll(scheme.onPrimary),
        elevation: const WidgetStatePropertyAll(0),
        minimumSize: const WidgetStatePropertyAll(Size(64, 56)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        ),
        shape: WidgetStatePropertyAll(
          Expressive.shape(Expressive.radiusMedium),
        ),
        textStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: 0,
          ),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
        elevation: const WidgetStatePropertyAll(0),
        minimumSize: const WidgetStatePropertyAll(Size(64, 56)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        ),
        shape: WidgetStatePropertyAll(
          Expressive.shape(Expressive.radiusMedium),
        ),
        textStyle: WidgetStatePropertyAll(
          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(scheme.primary),
        minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
        shape: WidgetStatePropertyAll(Expressive.shape(Expressive.radiusSmall)),
        textStyle: WidgetStatePropertyAll(
          TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(CircleBorder()),
        iconSize: const WidgetStatePropertyAll(22),
      ),
    ),
  );

  final textTheme = _expressiveTextTheme(base.textTheme, scheme);
  return base.copyWith(textTheme: textTheme, primaryTextTheme: textTheme);
}

/// Expressive type: heavy, tightly tracked display sizes over calm body copy.
TextTheme _expressiveTextTheme(TextTheme base, ColorScheme scheme) {
  final theme = base.apply(
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  return theme.copyWith(
    displayLarge: theme.displayLarge?.copyWith(
      fontWeight: FontWeight.w900,
      letterSpacing: -2.0,
      height: 0.98,
    ),
    displayMedium: theme.displayMedium?.copyWith(
      fontWeight: FontWeight.w900,
      letterSpacing: -1.6,
      height: 1.0,
    ),
    displaySmall: theme.displaySmall?.copyWith(
      fontWeight: FontWeight.w900,
      letterSpacing: -1.2,
      height: 1.05,
    ),
    headlineLarge: theme.headlineLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.9,
      height: 1.1,
    ),
    headlineMedium: theme.headlineMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.7,
      height: 1.15,
    ),
    headlineSmall: theme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
      height: 1.2,
    ),
    titleLarge: theme.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.45,
      height: 1.2,
    ),
    titleMedium: theme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
      height: 1.25,
    ),
    titleSmall: theme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.1,
      height: 1.25,
    ),
    labelLarge: theme.labelLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: 0.1,
    ),
    labelMedium: theme.labelMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
    ),
    labelSmall: theme.labelSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: 0.5,
    ),
    bodyLarge: theme.bodyLarge?.copyWith(height: 1.4),
    bodyMedium: theme.bodyMedium?.copyWith(height: 1.42),
    bodySmall: theme.bodySmall?.copyWith(height: 1.35),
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
          title: 'Autoscroll',
          debugShowCheckedModeBanner: false,
          theme: appTheme(Brightness.light, palette),
          darkTheme: appTheme(Brightness.dark, palette),
          themeMode: ThemeMode.system,
          // System bars tied to the Panels hex: the bars themselves are
          // painted by this app (Android 15 ignores window bar colors), and
          // contrast enforcement is off so the color is exact.
          builder: (context, child) {
            final bar = controller.statusBarColor;
            final bright = bar.computeLuminance() > 0.45
                ? Brightness.dark
                : Brightness.light;
            final overlay = SystemUiOverlayStyle(
              statusBarColor: bar,
              systemNavigationBarColor: bar,
              statusBarIconBrightness: bright,
              systemNavigationBarIconBrightness: bright,
              systemNavigationBarContrastEnforced: false,
            );
            // viewPadding stays correct while the keyboard is up.
            final padding = MediaQuery.viewPaddingOf(context);
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlay,
              child: Stack(
                children: [
                  Positioned.fill(child: child!),
                  if (padding.top > 0)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: padding.top,
                      child: ColoredBox(color: bar),
                    ),
                  if (padding.bottom > 0)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      height: padding.bottom,
                      child: ColoredBox(color: bar),
                    ),
                ],
              ),
            );
          },
          home: const HomeScreen(),
        );
      },
    );
  }
}
