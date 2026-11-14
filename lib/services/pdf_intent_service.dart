import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges Android's "open this PDF" intents (ACTION_VIEW) to the app.
class PdfIntentService {
  PdfIntentService._();

  static final PdfIntentService instance = PdfIntentService._();

  static const MethodChannel _channel = MethodChannel('pdf_reader/intents');

  /// Called when the app is already running and another PDF is opened with it.
  ValueChanged<String>? onPdfOpened;

  /// Listens for PDFs opened while the app is in the foreground.
  void listen() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openPdf' && call.arguments is String) {
        onPdfOpened?.call(call.arguments as String);
      }
    });
  }

  /// The PDF the app was launched with, if any.
  Future<String?> initialFile() async {
    try {
      final path = await _channel.invokeMethod<String>('getInitialFile');
      return (path == null || path.isEmpty) ? null : path;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Could not get the opening PDF: $error');
      return null;
    }
  }
}
