import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where the camera punch hole sits on the display, in logical pixels.
///
/// Flutter reports the status-bar inset but not the position of the cutout,
/// which is exactly what an island-shaped control needs in order to sit on
/// top of the lens instead of beside it.
@immutable
class DisplayCutout {
  const DisplayCutout({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
  double get width => right - left;
  double get height => bottom - top;

  @override
  String toString() => 'DisplayCutout($left, $top, $right, $bottom)';
}

/// Queries the platform for the cutout. Everything about the answer is
/// best-effort: devices without a cutout, other platforms and any platform
/// failure all resolve to null so the caller can fall back to the screen
/// centre.
abstract final class DisplayCutoutService {
  static const MethodChannel _channel = MethodChannel('autoscroll/display');

  static Future<DisplayCutout?> query() async {
    if (kIsWeb) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('getCutout');
      if (raw is! Map) return null;

      double? read(String key) => (raw[key] as num?)?.toDouble();
      final left = read('left');
      final top = read('top');
      final right = read('right');
      final bottom = read('bottom');
      if (left == null || top == null || right == null || bottom == null) {
        return null;
      }
      if (right <= left || bottom <= top) return null;
      return DisplayCutout(left: left, top: top, right: right, bottom: bottom);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
