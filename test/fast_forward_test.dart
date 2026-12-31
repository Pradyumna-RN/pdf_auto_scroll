import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:auto_scroll/providers/pdf_viewer_provider.dart';
import 'package:auto_scroll/theme/palette.dart';
import 'package:auto_scroll/widgets/fast_forward_button.dart';
import 'package:auto_scroll/widgets/fast_forward_sheet.dart';
import 'package:auto_scroll/widgets/pressable_scale.dart';

class _DocumentProvider extends PdfViewerProvider {
  @override
  bool get hasDocument => true;
}

Widget _fastForwardButtonHost(
  _DocumentProvider provider,
  PaletteController palette, {
  required VoidCallback onDoubleTap,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<PdfViewerProvider>.value(value: provider),
      ChangeNotifierProvider<PaletteController>.value(value: palette),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Center(
          child: Consumer<PdfViewerProvider>(
            builder: (context, current, _) => FastForwardButton(
              enabled: true,
              active: current.isFastForwarding,
              speed: current.fastForwardSpeed,
              minSpeed: PdfViewerProvider.minFastForwardSpeed,
              maxSpeed: PdfViewerProvider.maxFastForwardSpeed,
              semanticLabel: 'Fast-forward',
              onPressStart: () => current.setFastForwardHeld(true),
              onHoldEnd: () => current.setFastForwardHeld(false),
              onTapCommitted: () => current.toggleFastForward(),
              onDoubleTap: () {
                // Undo the first quick tap's toggle, mirroring the reader.
                current.toggleFastForward();
                onDoubleTap();
              },
              onSpeedChanged: (value) {
                current.updateFastForwardSpeed(value);
              },
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('fast-forward defaults to 4x with 1x..20x options', () {
    final provider = PdfViewerProvider();
    expect(provider.fastForwardSpeed, 4.0);
    expect(provider.isFastForwarding, isFalse);
    expect(provider.normalSpeed, 1.0);
    expect(
      PdfViewerProvider.fastForwardSpeeds,
      List<double>.generate(20, (index) => index + 1),
    );
    expect(PdfViewerProvider.maxFastForwardSpeed, 20.0);
    provider.dispose();
  });

  test('toggling fast-forward boosts speed and restores normal speed', () {
    final provider = _DocumentProvider();
    expect(provider.speed, 1.0);
    expect(provider.secondsPerPage, 60.0);

    provider.toggleFastForward();
    expect(provider.isFastForwarding, isTrue);
    expect(provider.speed, 4.0);
    expect(provider.secondsPerPage, 15.0);
    expect(provider.speedLabel, '4.00×');
    expect(provider.normalSpeed, 1.0);

    provider.toggleFastForward();
    expect(provider.isFastForwarding, isFalse);
    expect(provider.speed, 1.0);
    expect(provider.secondsPerPage, 60.0);
    provider.dispose();
  });

  test(
    'holding fast-forward is momentary and release restores state',
    () async {
      final provider = _DocumentProvider();

      provider.setFastForwardHeld(true);
      expect(provider.isFastForwarding, isTrue);
      expect(provider.isFastForwardLatched, isFalse);
      expect(provider.speed, 4.0);
      expect(provider.secondsPerPage, 15.0);

      provider.setFastForwardHeld(false);
      expect(provider.isFastForwarding, isFalse);
      expect(provider.speed, 1.0);

      // Holding while fast-forward is already latched keeps it latched after
      // release.
      await provider.setFastForwardSpeed(6);
      expect(provider.isFastForwardLatched, isTrue);
      provider.setFastForwardHeld(true);
      expect(provider.speed, 6.0);
      provider.setFastForwardHeld(false);
      expect(provider.isFastForwarding, isTrue);
      expect(provider.isFastForwardLatched, isTrue);
      expect(provider.speed, 6.0);

      // Turning the latch off clears a held preview too.
      provider.setFastForwardHeld(true);
      provider.toggleFastForward();
      expect(provider.isFastForwarding, isFalse);
      expect(provider.isFastForwardLatched, isFalse);
      expect(provider.speed, 1.0);
      provider.dispose();
    },
  );

  test('updating the fast-forward speed keeps the held state intact', () async {
    final provider = _DocumentProvider();
    provider.setFastForwardHeld(true);
    expect(provider.speed, 4.0);

    await provider.updateFastForwardSpeed(6.5);
    expect(provider.fastForwardSpeed, 6.5);
    expect(provider.fastForwardSpeedLabel, '6.50×');
    expect(provider.isFastForwarding, isTrue);
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.speed, 6.5);

    // Releasing the hold drops back to normal speed but keeps the new boost.
    provider.setFastForwardHeld(false);
    expect(provider.speed, 1.0);
    expect(provider.fastForwardSpeed, 6.5);

    await provider.updateFastForwardSpeed(99);
    expect(provider.fastForwardSpeed, 20.0);
    await provider.updateFastForwardSpeed(-5);
    expect(provider.fastForwardSpeed, 1.0);
    provider.dispose();
  });

  test(
    'leaving fast-forward at 1x restores the 4x default for next time',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final provider = _DocumentProvider();

      // Swiping down to 1x while holding still slows down during the hold, but
      // releasing snaps the stored boost back to the 4x default.
      provider.setFastForwardHeld(true);
      await provider.updateFastForwardSpeed(1);
      expect(provider.speed, 1.0);
      provider.setFastForwardHeld(false);
      expect(provider.isFastForwarding, isFalse);
      expect(provider.fastForwardSpeed, 4.0);
      expect(provider.speed, 1.0);

      provider.toggleFastForward();
      expect(provider.isFastForwarding, isTrue);
      expect(provider.speed, 4.0);
      provider.toggleFastForward();

      // Setting 1x explicitly stays active while latched, then resets when off.
      await provider.setFastForwardSpeed(1);
      expect(provider.isFastForwardLatched, isTrue);
      expect(provider.speed, 1.0);
      provider.toggleFastForward();
      expect(provider.isFastForwarding, isFalse);
      expect(provider.fastForwardSpeed, 4.0);
      provider.dispose();
    },
  );

  test(
    'choosing a fast-forward speed engages it and nudges adjust it',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final provider = _DocumentProvider();

      await provider.setFastForwardSpeed(7);
      expect(provider.fastForwardSpeed, 7.0);
      expect(provider.isFastForwarding, isTrue);
      expect(provider.speed, 7.0);

      await provider.nudgeSpeed(0.25);
      expect(provider.fastForwardSpeed, 7.25);
      expect(provider.isFastForwarding, isTrue);
      expect(provider.speed, 7.25);
      expect(provider.fastForwardSpeedLabel, '7.25×');

      await provider.nudgeSpeed(-0.25);
      expect(provider.fastForwardSpeed, 7.0);
      expect(provider.fastForwardSpeedLabel, '7×');

      await provider.setFastForwardSpeed(99);
      expect(provider.fastForwardSpeed, 20.0);
      await provider.setFastForwardSpeed(0);
      expect(provider.fastForwardSpeed, 1.0);

      // Changing the reading speed leaves fast-forward; a leftover 1x boost
      // snaps back to the 4x default rather than being kept.
      await provider.setSpeed(2.5);
      expect(provider.isFastForwarding, isFalse);
      expect(provider.normalSpeed, 2.5);
      expect(provider.speed, 2.5);
      expect(provider.fastForwardSpeed, 4.0);
      provider.dispose();
    },
  );

  test(
    'fast-forward speed is persisted and loaded clamped to 1x..20x',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pdf_fast_forward_speed': 17.0,
      });
      final provider = PdfViewerProvider();
      await provider.initialize();
      expect(provider.fastForwardSpeed, 17.0);
      expect(provider.isFastForwarding, isFalse);
      provider.dispose();

      SharedPreferences.setMockInitialValues(<String, Object>{
        'pdf_fast_forward_speed': 42.0,
      });
      final clamped = PdfViewerProvider();
      await clamped.initialize();
      expect(clamped.fastForwardSpeed, 20.0);
      clamped.dispose();
    },
  );

  testWidgets('fast-forward sheet shows 1x to 20x and returns the selection', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    double? picked;
    await tester.pumpWidget(
      ChangeNotifierProvider<PaletteController>(
        create: (_) => PaletteController()..load(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    picked = await showFastForwardSheet(
                      context,
                      selectedSpeed: 4,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Fast-forward'), findsOneWidget);
    expect(
      find.text('Choose how fast the fast-forward button scrolls.'),
      findsOneWidget,
    );
    for (var speed = 1; speed <= 20; speed++) {
      expect(find.text('$speed×'), findsOneWidget);
    }

    await tester.tap(find.text('17×'));
    await tester.pumpAndSettle();
    expect(picked, 17.0);
    expect(find.text('Fast-forward'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fast-forward sheet scrolls on a short screen to reach 20x', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    double? picked;
    await tester.pumpWidget(
      ChangeNotifierProvider<PaletteController>(
        create: (_) => PaletteController()..load(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async {
                    picked = await showFastForwardSheet(
                      context,
                      selectedSpeed: 4,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.text('20×'), 80);
    await tester.pumpAndSettle();
    await tester.tap(find.text('20×'));
    await tester.pumpAndSettle();
    expect(picked, 20.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('holding the fast-forward button boosts only while held', (
    WidgetTester tester,
  ) async {
    final provider = _DocumentProvider();
    final palette = PaletteController();
    await tester.pumpWidget(
      _fastForwardButtonHost(provider, palette, onDoubleTap: () {}),
    );

    final center = tester.getCenter(find.byType(FastForwardButton));
    final gesture = await tester.startGesture(center);
    await tester.pump();

    // Engages immediately on touch down, before the hold threshold.
    expect(provider.isFastForwarding, isTrue);
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.speed, 4.0);

    await tester.pump(const Duration(milliseconds: 320));
    await gesture.up();
    await tester.pump();

    // Releasing a held press returns to normal speed without latching.
    expect(provider.isFastForwarding, isFalse);
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.speed, 1.0);

    // A hold on an already-latched state keeps it latched after release.
    await provider.setFastForwardSpeed(6);
    await tester.pump();
    final secondHold = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 350));
    expect(provider.speed, 6.0);
    await secondHold.up();
    await tester.pump();
    expect(provider.isFastForwardLatched, isTrue);
    expect(provider.speed, 6.0);

    provider.dispose();
    palette.dispose();
  });

  testWidgets('swiping up while held speeds up and swiping down slows down', (
    WidgetTester tester,
  ) async {
    final provider = _DocumentProvider();
    final palette = PaletteController();
    await tester.pumpWidget(
      _fastForwardButtonHost(provider, palette, onDoubleTap: () {}),
    );

    final center = tester.getCenter(find.byType(FastForwardButton));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    expect(provider.isFastForwarding, isTrue);
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.speed, 4.0);

    // Each 28dp swipe notch changes the boost by 1x.
    await gesture.moveBy(const Offset(0, -28));
    await tester.pump();
    expect(provider.fastForwardSpeed, 5.0);
    expect(provider.speed, 5.0);

    await gesture.moveBy(const Offset(0, -28));
    await tester.pump();
    expect(provider.fastForwardSpeed, 6.0);
    expect(provider.speed, 6.0);

    await gesture.moveBy(const Offset(0, 28));
    await tester.pump();
    expect(provider.fastForwardSpeed, 5.0);

    await gesture.moveBy(const Offset(0, 28));
    await tester.pump();
    expect(provider.fastForwardSpeed, 4.0);

    // Clamps at 20x and reverses immediately from the limit.
    await gesture.moveBy(const Offset(0, -448));
    await tester.pump();
    expect(provider.fastForwardSpeed, 20.0);
    await gesture.moveBy(const Offset(0, 28));
    await tester.pump();
    expect(provider.fastForwardSpeed, 19.0);

    // A swipe counts as a hold, so releasing does not latch fast-forward on.
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(provider.isFastForwarding, isFalse);
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.speed, 1.0);
    expect(provider.fastForwardSpeed, 19.0);

    provider.dispose();
    palette.dispose();
  });

  testWidgets('swiping down to 1x then releasing leaves the next tap at 4x', (
    WidgetTester tester,
  ) async {
    final provider = _DocumentProvider();
    final palette = PaletteController();
    await tester.pumpWidget(
      _fastForwardButtonHost(provider, palette, onDoubleTap: () {}),
    );

    final center = tester.getCenter(find.byType(FastForwardButton));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    await gesture.moveBy(const Offset(0, 84));
    await tester.pump();
    expect(provider.fastForwardSpeed, 1.0);
    expect(provider.speed, 1.0);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 350));
    expect(provider.fastForwardSpeed, 4.0);
    expect(provider.isFastForwarding, isFalse);

    await tester.tap(find.byType(FastForwardButton));
    await tester.pump();
    expect(provider.isFastForwardLatched, isTrue);
    expect(provider.speed, 4.0);

    provider.dispose();
    palette.dispose();
  });

  testWidgets('swiping while latched changes the boost and stays latched', (
    WidgetTester tester,
  ) async {
    final provider = _DocumentProvider();
    final palette = PaletteController();
    await tester.pumpWidget(
      _fastForwardButtonHost(provider, palette, onDoubleTap: () {}),
    );
    await provider.setFastForwardSpeed(4);
    await tester.pump();

    final center = tester.getCenter(find.byType(FastForwardButton));
    final gesture = await tester.startGesture(center);
    await tester.pump();
    await gesture.moveBy(const Offset(0, -56));
    await tester.pump();
    expect(provider.fastForwardSpeed, 6.0);
    expect(provider.isFastForwardLatched, isTrue);

    await gesture.up();
    await tester.pump();
    expect(provider.isFastForwardLatched, isTrue);
    expect(provider.isFastForwarding, isTrue);
    expect(provider.speed, 6.0);

    provider.dispose();
    palette.dispose();
  });

  testWidgets('tapping latches fast-forward and tapping again turns it off', (
    WidgetTester tester,
  ) async {
    final provider = _DocumentProvider();
    final palette = PaletteController();
    await tester.pumpWidget(
      _fastForwardButtonHost(provider, palette, onDoubleTap: () {}),
    );

    await tester.tap(find.byType(FastForwardButton));
    await tester.pump();
    expect(provider.isFastForwardLatched, isTrue);
    expect(provider.isFastForwarding, isTrue);
    expect(provider.speed, 4.0);

    // Let the double-tap window expire before the next single tap.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.byType(FastForwardButton));
    await tester.pump();
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.isFastForwarding, isFalse);
    expect(provider.speed, 1.0);

    provider.dispose();
    palette.dispose();
  });

  testWidgets('double-tapping requests the picker without changing state', (
    WidgetTester tester,
  ) async {
    final provider = _DocumentProvider();
    final palette = PaletteController();
    var doubleTaps = 0;
    await tester.pumpWidget(
      _fastForwardButtonHost(
        provider,
        palette,
        onDoubleTap: () => doubleTaps++,
      ),
    );

    await tester.tap(find.byType(FastForwardButton));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byType(FastForwardButton));
    await tester.pump();
    expect(doubleTaps, 1);
    expect(provider.isFastForwarding, isFalse);
    expect(provider.isFastForwardLatched, isFalse);
    expect(provider.speed, 1.0);

    // When fast-forward was already latched on, double-tapping leaves it on.
    await provider.setFastForwardSpeed(6);
    await tester.pump();
    await tester.tap(find.byType(FastForwardButton));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byType(FastForwardButton));
    await tester.pump();
    expect(doubleTaps, 2);
    expect(provider.isFastForwardLatched, isTrue);
    expect(provider.isFastForwarding, isTrue);
    expect(provider.speed, 6.0);

    provider.dispose();
    palette.dispose();
  });

  testWidgets('PressableScale distinguishes single and double taps', (
    WidgetTester tester,
  ) async {
    var taps = 0;
    var doubleTaps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: PressableScale(
            onTap: () => taps++,
            onDoubleTap: () => doubleTaps++,
            child: const SizedBox(width: 52, height: 52),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(PressableScale));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    expect(taps, 1);
    expect(doubleTaps, 0);

    await tester.tap(find.byType(PressableScale));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byType(PressableScale));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(doubleTaps, 1);
  });
}
