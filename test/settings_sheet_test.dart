import 'dart:ui' show Size;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:auto_scroll/main.dart';
import 'package:auto_scroll/providers/pdf_viewer_provider.dart';
import 'package:auto_scroll/theme/palette.dart';

Future<void> _openSettings(WidgetTester tester) async {
  final title = find.text('Autoscroll');
  expect(title, findsOneWidget);
  await tester.tap(title);
  await tester.pump(const Duration(milliseconds: 80));
  await tester.tap(title);
  await tester.pumpAndSettle();
}

Future<PdfViewerProvider> _pumpApp(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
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
  return provider;
}

void main() {
  testWidgets('settings sheet shows new layout and applies presets', (
    WidgetTester tester,
  ) async {
    final provider = await _pumpApp(tester, const Size(390, 844));
    await _openSettings(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Brightness'), findsOneWidget);
    expect(find.text('Presets'), findsOneWidget);
    expect(find.text('Hex values'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    for (final name in ['Amber Dusk', 'Sunset', 'Forest', 'Ocean', 'Berry']) {
      expect(find.text(name), findsOneWidget);
    }

    await tester.tap(find.text('Ocean'));
    await tester.pumpAndSettle();
    final controller = Provider.of<PaletteController>(
      tester.element(find.text('Settings')),
      listen: false,
    );
    expect(PaletteController.toHex(controller.palette.tan), 'E8ECF5');
    expect(PaletteController.toHex(controller.palette.navy), '12324A');
    expect(PaletteController.toHex(controller.palette.amber), '2EC4B6');

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);
    expect(tester.takeException(), isNull);

    provider.dispose();
  });

  testWidgets('settings sheet scrolls on a narrow phone without overflow', (
    WidgetTester tester,
  ) async {
    final provider = await _pumpApp(tester, const Size(360, 800));
    await _openSettings(tester);

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Done'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsNothing);

    provider.dispose();
  });
}
