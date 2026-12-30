import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:auto_scroll/providers/pdf_viewer_provider.dart';
import 'package:auto_scroll/theme/palette.dart';
import 'package:auto_scroll/widgets/fast_forward_sheet.dart';
import 'package:auto_scroll/widgets/pressable_scale.dart';

class _DocumentProvider extends PdfViewerProvider {
  @override
  bool get hasDocument => true;
}

void main() {
  test('fast-forward defaults to 4x with 1x..10x options', () {
    final provider = PdfViewerProvider();
    expect(provider.fastForwardSpeed, 4.0);
    expect(provider.isFastForwarding, isFalse);
    expect(provider.normalSpeed, 1.0);
    expect(PdfViewerProvider.fastForwardSpeeds, [
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
    ]);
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
      expect(provider.fastForwardSpeed, 10.0);
      await provider.setFastForwardSpeed(0);
      expect(provider.fastForwardSpeed, 1.0);

      // Changing the reading speed leaves fast-forward and keeps the chosen
      // fast-forward speed for next time.
      await provider.setSpeed(2.5);
      expect(provider.isFastForwarding, isFalse);
      expect(provider.normalSpeed, 2.5);
      expect(provider.speed, 2.5);
      expect(provider.fastForwardSpeed, 1.0);
      provider.dispose();
    },
  );

  test(
    'fast-forward speed is persisted and loaded clamped to 1x..10x',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pdf_fast_forward_speed': 8.0,
      });
      final provider = PdfViewerProvider();
      await provider.initialize();
      expect(provider.fastForwardSpeed, 8.0);
      expect(provider.isFastForwarding, isFalse);
      provider.dispose();

      SharedPreferences.setMockInitialValues(<String, Object>{
        'pdf_fast_forward_speed': 42.0,
      });
      final clamped = PdfViewerProvider();
      await clamped.initialize();
      expect(clamped.fastForwardSpeed, 10.0);
      clamped.dispose();
    },
  );

  testWidgets('fast-forward sheet shows 1x to 10x and returns the selection', (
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
    for (var speed = 1; speed <= 10; speed++) {
      expect(find.text('$speed×'), findsOneWidget);
    }

    await tester.tap(find.text('7×'));
    await tester.pumpAndSettle();
    expect(picked, 7.0);
    expect(find.text('Fast-forward'), findsNothing);
    expect(tester.takeException(), isNull);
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
