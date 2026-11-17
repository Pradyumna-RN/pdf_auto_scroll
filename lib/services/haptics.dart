import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One place for tactile feedback, so the app has a consistent vocabulary:
///
/// * [selection] — a light tick when a choice snaps into place (speed presets,
///   palette swatches, scrubber page boundaries).
/// * [tap] — a soft confirm for ordinary buttons.
/// * [toggle] — the firmer thump for play/pause, the one action you take
///   without looking.
///
/// Feedback is skipped on web, where the platform call is a no-op, and devices
/// that have haptics disabled simply ignore it.
abstract final class Haptics {
  /// Muted by widget tests, which have no platform channel to answer.
  static bool muted = false;

  static bool get _enabled => !muted && !kIsWeb;

  static void selection() {
    if (_enabled) unawaited(HapticFeedback.selectionClick());
  }

  static void tap() {
    if (_enabled) unawaited(HapticFeedback.lightImpact());
  }

  static void toggle() {
    if (_enabled) unawaited(HapticFeedback.mediumImpact());
  }
}
