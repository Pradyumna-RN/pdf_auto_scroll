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

    expect(find.text('Autoscroll PDF'), findsOneWidget);
    expect(find.text('Open PDF'), findsOneWidget);
    expect(find.text('Reading controls'), findsOneWidget);
    expect(find.text('No recent document'), findsOneWidget);

    provider.dispose();
  });
}
