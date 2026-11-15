import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:auto_scroll/main.dart';
import 'package:auto_scroll/providers/pdf_viewer_provider.dart';
import 'package:auto_scroll/theme/palette.dart';

void main() {
  testWidgets('home screen shows open action and reading controls', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final provider = PdfViewerProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PdfViewerProvider>.value(value: provider),
          ChangeNotifierProvider<PaletteController>(
            create: (_) => PaletteController()..load(),
          ),
        ],
        child: const AutoScrollApp(),
      ),
    );
    await tester.pump();

    expect(find.text('Autoscroll'), findsOneWidget);
    expect(find.text('Open PDF'), findsOneWidget);
    expect(find.text('Reading controls'), findsOneWidget);
    expect(find.text('No recent document'), findsOneWidget);

    provider.dispose();
  });

  testWidgets('home screen fits a narrow phone and keeps presets on one row', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final provider = PdfViewerProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<PdfViewerProvider>.value(value: provider),
          ChangeNotifierProvider<PaletteController>(
            create: (_) => PaletteController()..load(),
          ),
        ],
        child: const AutoScrollApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    const labels = <String>['0.5×', '1×', '1.5×', '2×', '3×'];
    final tops = <double>[
      for (final label in labels) tester.getRect(find.text(label)).top,
    ];
    // Every preset sits on the same line: one row, never a wrapped grid.
    for (final top in tops) {
      expect(top, closeTo(tops.first, 0.5));
    }

    // The pace block is flush right: label and value share a right edge.
    final paceLabel = tester.getRect(find.text('PACE'));
    final paceValue = tester.getRect(find.text(provider.paceLabel));
    expect(paceLabel.right, closeTo(paceValue.right, 0.5));

    provider.dispose();
  });
}
