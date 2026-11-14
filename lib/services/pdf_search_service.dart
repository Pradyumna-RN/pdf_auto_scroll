import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A single search hit inside the PDF.
class PdfSearchResult {
  const PdfSearchResult({required this.page, required this.snippet});

  final int page;
  final String snippet;
}

/// Runs text searches inside a PDF. Extraction happens natively (PDFBox) so it
/// works on documents the renderer has already loaded.
class PdfSearchService {
  PdfSearchService._();

  static final PdfSearchService instance = PdfSearchService._();

  static const MethodChannel _channel = MethodChannel('pdf_reader/intents');

  Future<List<PdfSearchResult>> search({
    required String path,
    required String query,
  }) async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('searchPdf', {
        'path': path,
        'query': query,
      });

      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map((item) {
            return PdfSearchResult(
              page: (item['page'] as num?)?.toInt() ?? 1,
              snippet: (item['snippet'] as String?) ?? '',
            );
          })
          .toList(growable: false);
    } on MissingPluginException {
      if (kDebugMode) {
        debugPrint('Search is only available on Android.');
      }
      rethrow;
    } on PlatformException catch (error) {
      debugPrint('PDF search failed: $error');
      rethrow;
    }
  }
}
