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

class AutoScrollApp extends StatelessWidget {
  const AutoScrollApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Autoscroll PDF',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F6BED),
          brightness: Brightness.light,
          surface: const Color(0xFFF6F7FB),
        ),
        useMaterial3: true,
        sliderTheme: const SliderThemeData(trackHeight: 4),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF8296FF),
          brightness: Brightness.dark,
          surface: const Color(0xFF101216),
        ),
        useMaterial3: true,
        sliderTheme: const SliderThemeData(trackHeight: 4),
      ),
      themeMode: ThemeMode.system,
      home: const HomeScreen(),
    );
  }
}
