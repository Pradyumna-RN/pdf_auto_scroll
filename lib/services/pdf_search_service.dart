import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A single match highlight rectangle, normalized to page bounds (0..1).
class PdfFindMatch {
  const PdfFindMatch({
    required this.page,
    required this.match,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.rotation,
  });

  /// 1-based page number.
  final int page;

  /// Identifier shared by every rectangle of one logical occurrence. A phrase
  /// that wraps across lines yields several rects with the same [match].
  final int match;

  /// Normalized left edge of the glyph run, in page widths.
  final double x;

  /// Normalized top edge of the glyph run, in page heights.
  final double y;

  /// Normalized width, in page widths.
  final double w;

  /// Normalized height, in page heights.
  final double h;

  /// Page rotation in degrees (0/90/180/270).
  final int rotation;
}

/// Runs text searches inside a PDF. Match extraction happens natively
/// (PDFBox) and returns rectangles for highlighting.
class PdfSearchService {
  PdfSearchService._();

  static final PdfSearchService instance = PdfSearchService._();

  static const MethodChannel _channel = MethodChannel('pdf_reader/intents');

  /// Returns all matches for [query], capped at 500, in reading order.
  Future<List<PdfFindMatch>> findMatches({
    required String path,
    required String query,
  }) async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('findMatches', {
        'path': path,
        'query': query,
      });
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (item) => PdfFindMatch(
              page: (item['page'] as num?)?.toInt() ?? 1,
              match: (item['match'] as num?)?.toInt() ?? 0,
              x: (item['x'] as num?)?.toDouble() ?? 0,
              y: (item['y'] as num?)?.toDouble() ?? 0,
              w: (item['w'] as num?)?.toDouble() ?? 0,
              h: (item['h'] as num?)?.toDouble() ?? 0,
              rotation: (item['rotation'] as num?)?.toInt() ?? 0,
            ),
          )
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      if (kDebugMode) {
        debugPrint('PDF find failed: $error');
      }
      rethrow;
    }
  }

  /// Drops the cached session used to serve fast repeated searches.
  Future<void> clearFindCache() async {
    try {
      await _channel.invokeMethod<void>('clearFindCache');
    } on PlatformException {
      // Missing plugin on non-Android platforms; nothing to clear.
    }
  }
}
