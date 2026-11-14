import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The three colors the whole app derives from. Nothing about them is
/// permanent — users can override them at runtime via the hidden palette
/// menu on the home logo.
///
/// Derived solids are computed by mixing toward white/navy where layering
/// is needed; no shadows or gradients anywhere.
class Palette {
  const Palette({required this.tan, required this.navy, required this.amber});

  static const Palette defaults = Palette(
    tan: Color(0xFFE6D5B7),
    navy: Color(0xFF0000FF), // DIAGNOSTIC — temporarily pure blue
    amber: Color(0xFFFFA649),
  );

  /// Light-mode background / text on navy.
  final Color tan;

  /// Dark-mode background and the reader's control panel (both themes).
  final Color navy;

  /// Accent used for buttons, icons and sliders.
  final Color amber;

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t) ?? a;

  // Derived light-theme solids
  Color get cardWhite => _mix(tan, const Color(0xFFFFFFFF), 0.92);
  Color get tanLow => _mix(tan, const Color(0xFFFFFFFF), 0.55);
  Color get tanHigh => _mix(tan, navy, 0.14);
  Color get outlineLight => _mix(tan, navy, 0.30);
  Color get onTan => _mix(navy, tan, 0.22);

  // Derived dark-theme solids
  Color get surfaceLowest => _mix(navy, const Color(0xFF000000), 0.18);
  Color get navyLow => _mix(navy, const Color(0xFFFFFFFF), 0.07);
  Color get navyHigh => _mix(navy, const Color(0xFFFFFFFF), 0.14);
  Color get outlineDark => _mix(navy, tan, 0.30);
  Color get tanMuted => _mix(tan, navy, 0.35);
}

enum PaletteSlot { tan, navy, amber }

enum StatusBarFollow { surface, panels, accent }

class PaletteController extends ChangeNotifier {
  static const String _tanKey = 'palette_tan';
  static const String _navyKey = 'palette_navy';
  static const String _amberKey = 'palette_amber';
  static const String _statusBarKey = 'palette_statusbar';

  Palette _palette = Palette.defaults;
  StatusBarFollow _follow = StatusBarFollow.surface;
  Timer? _persistTimer;
  Palette get palette => _palette;
  Color get tan => _palette.tan;
  Color get navy => _palette.navy;
  Color get amber => _palette.amber;

  /// Which color the system bars follow. Defaults to the dominant
  /// surface so the bar blends into whatever the user picked.
  StatusBarFollow get follow => _follow;

  Color get statusBarColor => switch (_follow) {
    StatusBarFollow.surface => _palette.tan,
    StatusBarFollow.panels => _palette.navy,
    StatusBarFollow.accent => _palette.amber,
  };

  Future<void> setFollow(StatusBarFollow follow) async {
    _follow = follow;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusBarKey, follow.name);
  }

  /// Parses `#RRGGBB` or `RRGGBB` (case-insensitive). Returns null if invalid.
  static Color? parseHex(String input) {
    var hex = input.trim().replaceAll('#', '');
    if (hex.length != 6) return null;
    final value = int.tryParse(hex, radix: 16);
    if (value == null) return null;
    return Color(0xFF000000 | value);
  }

  /// `RRGGBB` uppercase, no leading hash.
  static String toHex(Color color) => (color.toARGB32() & 0x00FFFFFF)
      .toRadixString(16)
      .padLeft(6, '0')
      .toUpperCase();

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tan =
          parseHex(prefs.getString(_tanKey) ?? '') ?? Palette.defaults.tan;
      final navy =
          parseHex(prefs.getString(_navyKey) ?? '') ?? Palette.defaults.navy;
      final amber =
          parseHex(prefs.getString(_amberKey) ?? '') ?? Palette.defaults.amber;
      _palette = Palette(tan: tan, navy: navy, amber: amber);
      final statusBar = prefs.getString(_statusBarKey);
      _follow = StatusBarFollow.values.firstWhere(
        (value) => value.name == statusBar,
        orElse: () => StatusBarFollow.surface,
      );
      notifyListeners();
    } catch (_) {
      // Keep defaults if preferences are unavailable.
    }
  }

  /// Applies immediately but batches the actual write via a short debounce,
  /// so dragging a color wheel doesn't hit SharedPreferences every frame.
  void setColor(PaletteSlot slot, Color color) {
    final next = switch (slot) {
      PaletteSlot.tan => Palette(tan: color, navy: navy, amber: amber),
      PaletteSlot.navy => Palette(tan: tan, navy: color, amber: amber),
      PaletteSlot.amber => Palette(tan: tan, navy: navy, amber: color),
    };
    _palette = next;
    notifyListeners();
    _schedulePersist();
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 250), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tanKey, toHex(tan));
      await prefs.setString(_navyKey, toHex(navy));
      await prefs.setString(_amberKey, toHex(amber));
    });
  }

  Future<void> reset() async {
    _persistTimer?.cancel();
    _palette = Palette.defaults;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tanKey);
    await prefs.remove(_navyKey);
    await prefs.remove(_amberKey);
  }
}
