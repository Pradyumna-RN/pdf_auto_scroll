import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/haptics.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import 'pressable_scale.dart';

/// Opens the hidden settings / color customization menu (double-tap the home
/// logo).
Future<void> showPaletteSheet(
  BuildContext context, {
  VoidCallback? onCheckForUpdates,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ChangeNotifierProvider.value(
      value: context.read<PaletteController>(),
      child: PaletteSheet(onCheckForUpdates: onCheckForUpdates),
    ),
  );
}

/// Ready-made trios users can apply with one tap.
const List<(String name, int surface, int panel, int accent)> _presets = [
  ('Amber Dusk', 0xE6D5B7, 0x1F2240, 0xFFA649),
  ('Sunset', 0xF3E3D4, 0x2B1B36, 0xFF6B35),
  ('Forest', 0xE8E6D5, 0x1F2F28, 0xE66F51),
  ('Ocean', 0xE8ECF5, 0x12324A, 0x2EC4B6),
  ('Berry', 0xF4E6EE, 0x331B30, 0xF72585),
];

/// Warm near-black colors derived from the three palette slots, so the sheet
/// keeps its dark card look in both light and dark system themes.
class _SheetColors {
  const _SheetColors({
    required this.sheet,
    required this.card,
    required this.rim,
    required this.meta,
    required this.button,
    required this.track,
    required this.fieldBg,
    required this.fieldRim,
    required this.handle,
    required this.text,
    required this.amber,
    required this.navy,
    required this.error,
  });

  factory _SheetColors.from(Palette palette, ColorScheme scheme) {
    Color mix(double t) => Color.lerp(palette.navy, palette.tan, t)!;
    return _SheetColors(
      sheet: mix(0.05),
      card: mix(0.065),
      rim: mix(0.51),
      meta: Color.lerp(palette.tan, palette.navy, 0.22)!,
      button: mix(0.17),
      track: mix(0.22),
      fieldBg: mix(0.11),
      fieldRim: mix(0.22),
      handle: mix(0.30),
      text: Color.lerp(palette.tan, Colors.white, 0.05)!,
      amber: palette.amber,
      navy: palette.navy,
      error: scheme.error,
    );
  }

  final Color sheet;
  final Color card;
  final Color rim;
  final Color meta;
  final Color button;
  final Color track;
  final Color fieldBg;
  final Color fieldRim;
  final Color handle;
  final Color text;
  final Color amber;
  final Color navy;
  final Color error;
}

class PaletteSheet extends StatefulWidget {
  const PaletteSheet({super.key, this.onCheckForUpdates});

  /// Runs after the sheet closes, so the home screen can show update feedback.
  final VoidCallback? onCheckForUpdates;

  @override
  State<PaletteSheet> createState() => _PaletteSheetState();
}

class _PaletteSheetState extends State<PaletteSheet> {
  late final TextEditingController _surface;
  late final TextEditingController _panel;
  late final TextEditingController _accent;
  final Map<PaletteSlot, bool> _invalid = <PaletteSlot, bool>{
    PaletteSlot.tan: false,
    PaletteSlot.navy: false,
    PaletteSlot.amber: false,
  };
  late PaletteSlot _slot;
  late HSVColor _hsv;

  // Swipe-down to dismiss. The sheet is one tall scrollable, so the modal
  // route never sees the drag; watch raw pointer movement instead and close
  // once the content is already at the top and the user pulls down far enough.
  final ScrollController _scrollController = ScrollController();
  double _dragDown = 0;
  double _lastPointerY = 0;
  int? _dragPointer;

  @override
  void initState() {
    super.initState();
    final palette = context.read<PaletteController>().palette;
    _slot = PaletteSlot.navy;
    _hsv = HSVColor.fromColor(palette.navy);
    _surface = TextEditingController(
      text: PaletteController.toHex(palette.tan),
    );
    _panel = TextEditingController(text: PaletteController.toHex(palette.navy));
    _accent = TextEditingController(
      text: PaletteController.toHex(palette.amber),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _surface.dispose();
    _panel.dispose();
    _accent.dispose();
    super.dispose();
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_dragPointer != null) return;
    if (!_scrollController.hasClients || _scrollController.offset > 0.5) {
      _dragPointer = null;
      _dragDown = 0;
      return;
    }
    _dragPointer = event.pointer;
    _lastPointerY = event.position.dy;
    _dragDown = 0;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _dragPointer) return;
    if (!_scrollController.hasClients || _scrollController.offset > 0.5) {
      _dragDown = 0;
      return;
    }
    final delta = event.position.dy - _lastPointerY;
    _lastPointerY = event.position.dy;
    if (delta > 0) _dragDown += delta;
  }

  void _handlePointerEnd(PointerEvent event) {
    if (event.pointer != _dragPointer) return;
    _dragPointer = null;
    final dragged = _dragDown;
    _dragDown = 0;
    if (dragged > 84 && mounted) {
      Haptics.selection();
      Navigator.of(context).maybePop();
    }
  }

  void _onChanged(PaletteSlot slot, String value) {
    final color = PaletteController.parseHex(value);
    setState(() => _invalid[slot] = color == null);
    if (color != null) {
      context.read<PaletteController>().setColor(slot, color);
      if (slot == _slot) setState(() => _hsv = HSVColor.fromColor(color));
    }
  }

  Color _colorOf(PaletteSlot slot, Palette palette) => switch (slot) {
    PaletteSlot.tan => palette.tan,
    PaletteSlot.navy => palette.navy,
    PaletteSlot.amber => palette.amber,
  };

  void _selectSlot(PaletteSlot slot) {
    final palette = context.read<PaletteController>().palette;
    setState(() {
      _slot = slot;
      _hsv = HSVColor.fromColor(_colorOf(slot, palette));
    });
  }

  void _syncFields() {
    final palette = context.read<PaletteController>().palette;
    _surface.text = PaletteController.toHex(palette.tan);
    _panel.text = PaletteController.toHex(palette.navy);
    _accent.text = PaletteController.toHex(palette.amber);
  }

  void _applyWheel(HSVColor next) {
    final previous = _hsv;
    setState(() => _hsv = next);
    context.read<PaletteController>().setColor(_slot, next.toColor());
    _syncFields();
    // The wheel has no discrete stops, so tick on coarse buckets: every 10
    // degrees of hue or 10% of saturation.
    if ((next.hue / 10).round() != (previous.hue / 10).round() ||
        (next.saturation * 10).round() != (previous.saturation * 10).round()) {
      Haptics.selection();
    }
  }

  void _applyHsvValue(double value) {
    final previous = _hsv.value;
    _applyWheel(_hsv.withValue(value));
    // Brightness: one tick per 5%, so the slider reads as a stepped dial.
    if ((value * 20).round() != (previous * 20).round()) {
      Haptics.selection();
    }
  }

  void _applyPreset((String, int, int, int) preset) {
    final (_, surface, panel, accent) = preset;
    final controller = context.read<PaletteController>();
    controller.setColor(PaletteSlot.tan, Color(0xFF000000 | surface));
    controller.setColor(PaletteSlot.navy, Color(0xFF000000 | panel));
    controller.setColor(PaletteSlot.amber, Color(0xFF000000 | accent));
    _syncFields();
    final color = switch (_slot) {
      PaletteSlot.tan => Color(0xFF000000 | surface),
      PaletteSlot.navy => Color(0xFF000000 | panel),
      PaletteSlot.amber => Color(0xFF000000 | accent),
    };
    setState(() {
      _invalid.updateAll((_, _) => false);
      _hsv = HSVColor.fromColor(color);
    });
  }

  Future<void> _reset() async {
    final controller = context.read<PaletteController>();
    await controller.reset();
    if (!mounted) return;
    _syncFields();
    setState(() {
      _invalid.updateAll((_, _) => false);
      _hsv = HSVColor.fromColor(_colorOf(_slot, controller.palette));
    });
  }

  Widget _slotTab({
    required PaletteSlot slot,
    required String label,
    required Color fill,
    required _SheetColors colors,
  }) {
    final selected = _slot == slot;
    final shape = Expressive.shape(
      30,
      side: selected
          ? BorderSide(color: colors.amber, width: 2)
          : BorderSide.none,
    );
    final foreground = selected
        ? colors.text
        : (fill.computeLuminance() > 0.4 ? colors.navy : colors.text);

    return Expanded(
      child: PressableScale(
        key: ValueKey('swatch-$slot'),
        pressedScale: 0.95,
        semanticLabel: 'Edit $label color',
        onTap: () {
          Haptics.selection();
          _selectSlot(slot);
        },
        child: Container(
          height: 64,
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            shape: shape,
            color: selected ? colors.navy : fill,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(Icons.check_rounded, size: 19, color: foreground),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.1,
                    height: 1.0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _presetTile(
    (String, int, int, int) preset, {
    required _SheetColors colors,
  }) {
    final (name, surface, panel, accent) = preset;
    final shape = Expressive.shape(20);

    return Expanded(
      child: PressableScale(
        pressedScale: 0.94,
        semanticLabel: 'Apply $name palette',
        onTap: () {
          Haptics.selection();
          _applyPreset(preset);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipPath(
              clipper: ShapeBorderClipper(shape: shape),
              child: SizedBox(
                height: 52,
                child: Column(
                  children: [
                    Expanded(
                      flex: 26,
                      child: ColoredBox(
                        color: Color(0xFF000000 | surface),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Expanded(
                      flex: 15,
                      child: ColoredBox(
                        color: Color(0xFF000000 | panel),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Expanded(
                      flex: 11,
                      child: ColoredBox(
                        color: Color(0xFF000000 | accent),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 15,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.meta,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String text, Color color) {
    return Text(
      text,
      style: TextStyle(
        color: color,
        fontSize: 20,
        fontWeight: FontWeight.w900,
        letterSpacing: -0.2,
        height: 1.0,
      ),
    );
  }

  Widget _hexField({
    required String label,
    required TextEditingController controller,
    required PaletteSlot slot,
    required _SheetColors colors,
  }) {
    final error = _invalid[slot] == true;
    final borderColor = error ? colors.error : colors.fieldRim;

    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.meta,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 44,
            child: TextField(
              controller: controller,
              keyboardType: TextInputType.visiblePassword,
              maxLength: 7,
              textCapitalization: TextCapitalization.characters,
              style: TextStyle(
                color: colors.text,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
                height: 1.0,
              ),
              inputFormatters: [
                TextInputFormatter.withFunction(
                  (oldValue, newValue) =>
                      newValue.copyWith(text: newValue.text.toUpperCase()),
                ),
              ],
              onChanged: (value) => _onChanged(slot, value),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                prefixText: '#',
                prefixStyle: TextStyle(
                  color: colors.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                  height: 1.0,
                ),
                filled: true,
                fillColor: colors.fieldBg,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: borderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: borderColor),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: error ? colors.error : colors.amber,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final colors = _SheetColors.from(palette, Theme.of(context).colorScheme);
    final sheetShape = RoundedSuperellipseBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(44)),
    );
    final hasInvalid = _invalid.values.any((invalid) => invalid);

    return Listener(
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerEnd,
      onPointerCancel: _handlePointerEnd,
      child: Container(
        decoration: ShapeDecoration(
          shape: sheetShape,
          color: colors.sheet,
          shadows: [
            BoxShadow(
              color: colors.navy.withValues(alpha: 0.55),
              blurRadius: 40,
              offset: const Offset(0, -10),
              spreadRadius: -12,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          shape: sheetShape,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: 12),
            child: SingleChildScrollView(
              controller: _scrollController,
              physics: const ClampingScrollPhysics(),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  10,
                  20,
                  MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 5,
                        decoration: BoxDecoration(
                          color: colors.handle,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Header: title + reset circle.
                    SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Settings',
                              style: TextStyle(
                                color: colors.text,
                                fontSize: 34,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.8,
                                height: 1.0,
                              ),
                            ),
                          ),
                          Tooltip(
                            message: 'Reset to defaults',
                            child: PressableScale(
                              pressedScale: 0.9,
                              semanticLabel: 'Reset to defaults',
                              onTap: () {
                                Haptics.tap();
                                _reset();
                              },
                              child: Container(
                                width: 44,
                                height: 44,
                                decoration: ShapeDecoration(
                                  shape: const CircleBorder(),
                                  color: colors.button,
                                ),
                                child: Icon(
                                  Icons.restart_alt_rounded,
                                  size: 24,
                                  color: colors.text,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 15),
                    // Slot tabs: Surface / Panels / Accent.
                    Row(
                      children: [
                        _slotTab(
                          slot: PaletteSlot.tan,
                          label: 'Surface',
                          fill: palette.tan,
                          colors: colors,
                        ),
                        const SizedBox(width: 8),
                        _slotTab(
                          slot: PaletteSlot.navy,
                          label: 'Panels',
                          fill: palette.navy,
                          colors: colors,
                        ),
                        const SizedBox(width: 8),
                        _slotTab(
                          slot: PaletteSlot.amber,
                          label: 'Accent',
                          fill: palette.amber,
                          colors: colors,
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    // Wheel + brightness card.
                    Container(
                      height: 246,
                      padding: const EdgeInsets.fromLTRB(16, 16, 20, 14),
                      decoration: ShapeDecoration(
                        shape: Expressive.shape(
                          32,
                          side: BorderSide(color: colors.rim, width: 1.5),
                        ),
                        color: colors.card,
                      ),
                      child: Column(
                        children: [
                          Center(
                            child: _ColorWheel(
                              hsv: _hsv,
                              onChanged: _applyWheel,
                            ),
                          ),
                          const Spacer(),
                          SizedBox(
                            height: 24,
                            child: Row(
                              children: [
                                Text(
                                  'Brightness',
                                  style: TextStyle(
                                    color: colors.meta,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    height: 1.0,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _BrightnessSlider(
                                    value: _hsv.value,
                                    onChanged: _applyHsvValue,
                                    trackColor: colors.track,
                                    thumbColor: colors.amber,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 19),
                    // Presets.
                    _sectionTitle('Presets', colors.text),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        for (var i = 0; i < _presets.length; i++) ...[
                          if (i > 0) const SizedBox(width: 5),
                          _presetTile(_presets[i], colors: colors),
                        ],
                      ],
                    ),
                    const SizedBox(height: 20),
                    // Hex fields.
                    _sectionTitle('Hex values', colors.text),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _hexField(
                          label: 'Surface',
                          controller: _surface,
                          slot: PaletteSlot.tan,
                          colors: colors,
                        ),
                        const SizedBox(width: 9),
                        _hexField(
                          label: 'Panels',
                          controller: _panel,
                          slot: PaletteSlot.navy,
                          colors: colors,
                        ),
                        const SizedBox(width: 9),
                        _hexField(
                          label: 'Accent',
                          controller: _accent,
                          slot: PaletteSlot.amber,
                          colors: colors,
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    SizedBox(
                      height: 16,
                      child: hasInvalid
                          ? Text(
                              'Enter 6 hex digits (RRGGBB), e.g. FF4921',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.error,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(height: 20),
                    if (widget.onCheckForUpdates != null) ...[
                      PressableScale(
                        pressedScale: 0.97,
                        semanticLabel: 'Check for updates',
                        onTap: () {
                          Haptics.tap();
                          final check = widget.onCheckForUpdates;
                          Navigator.of(context).pop();
                          check?.call();
                        },
                        child: Container(
                          height: 44,
                          alignment: Alignment.center,
                          decoration: ShapeDecoration(
                            shape: Expressive.shape(
                              22,
                              side: BorderSide(color: colors.rim, width: 1.5),
                            ),
                            color: Colors.transparent,
                          ),
                          child: Text(
                            'Check for updates',
                            style: TextStyle(
                              color: colors.text,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 13),
                    ],
                    PressableScale(
                      pressedScale: 0.97,
                      semanticLabel: 'Done',
                      onTap: () {
                        Haptics.tap();
                        Navigator.of(context).pop();
                      },
                      child: Container(
                        height: 60,
                        alignment: Alignment.center,
                        decoration: ShapeDecoration(
                          shape: Expressive.shape(30),
                          color: colors.amber,
                        ),
                        child: Text(
                          'Done',
                          style: TextStyle(
                            color: colors.navy,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A self-contained HSV color wheel: hue on the outer ring, saturation inside
/// it (white center, full-strength colour edge), with a ring thumb showing the
/// active hue + colour and an inner thumb showing the saturation position.
class _ColorWheel extends StatelessWidget {
  const _ColorWheel({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  static const double _size = 180;
  static const double _ringThickness = 26;
  static const double _gap = 2;
  static const double _diskRadius = _size / 2 - _ringThickness - _gap;

  void _handlePosition(Offset local, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final dx = local.dx - center.dx;
    final dy = local.dy - center.dy;
    final distance = math.sqrt(dx * dx + dy * dy);

    double hue = hsv.hue;
    double saturation = hsv.saturation;

    if (distance > _diskRadius + _gap / 2) {
      final angle =
          (math.atan2(dy, dx) + math.pi / 2 + 2 * math.pi) % (2 * math.pi);
      hue = angle / (2 * math.pi) * 360.0;
    } else {
      saturation = (distance / _diskRadius).clamp(0.0, 1.0);
    }

    // Touching the wheel while the colour is black (value 0, as in the default
    // Panels slot) would otherwise leave the colour unchanged; lift value so
    // the chosen hue/saturation becomes visible right away.
    final value = hsv.value < 0.06 ? 1.0 : hsv.value;
    onChanged(HSVColor.fromAHSV(1.0, hue, saturation, value));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanDown: (d) =>
          _handlePosition(d.localPosition, const Size.square(_size)),
      onPanStart: (d) =>
          _handlePosition(d.localPosition, const Size.square(_size)),
      onPanUpdate: (d) =>
          _handlePosition(d.localPosition, const Size.square(_size)),
      onTapDown: (d) =>
          _handlePosition(d.localPosition, const Size.square(_size)),
      child: CustomPaint(
        size: const Size.square(_size),
        painter: _WheelPainter(hsv),
      ),
    );
  }
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.hsv);

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    const ringThickness = _ColorWheel._ringThickness;
    const diskRadius = _ColorWheel._diskRadius;
    const steps = 360;

    // Hue ring: flat hue wedges, red at the top moving clockwise.
    final ringRadius = radius - ringThickness / 2;
    final ringRect = Rect.fromCircle(center: center, radius: ringRadius);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringThickness;
    for (var i = 0; i < steps; i++) {
      ringPaint.color = HSVColor.fromAHSV(
        1.0,
        i * 360.0 / steps,
        1.0,
        1.0,
      ).toColor();
      final start = -math.pi / 2 + i * (2 * math.pi / steps);
      canvas.drawArc(
        ringRect,
        start,
        (2 * math.pi / steps) + 0.04,
        false,
        ringPaint,
      );
    }

    // Inner disk: saturation ramp for the current hue. The 2dp gap around it
    // lets the card background act as a dark outline separating it from the
    // ring.
    final diskPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.white,
          HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor(),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: diskRadius));
    canvas.drawCircle(center, diskRadius, diskPaint);

    final angle = hsv.hue / 360.0 * 2 * math.pi - math.pi / 2;
    final currentColor = HSVColor.fromAHSV(
      1.0,
      hsv.hue,
      hsv.saturation,
      hsv.value,
    ).toColor();

    // Saturation thumb inside the disk (hidden at the extremes; the ring thumb
    // takes over when saturation is full).
    if (hsv.saturation > 0.02 && hsv.saturation < 0.98 && hsv.value > 0.02) {
      final satRadius = diskRadius * hsv.saturation;
      final satThumb = Offset(
        center.dx + math.cos(angle) * satRadius,
        center.dy + math.sin(angle) * satRadius,
      );
      canvas.drawCircle(satThumb, 8.5, Paint()..color = Colors.white);
      canvas.drawCircle(satThumb, 6, Paint()..color = currentColor);
    }

    // Hue thumb centered on the ring.
    final ringThumb = Offset(
      center.dx + math.cos(angle) * ringRadius,
      center.dy + math.sin(angle) * ringRadius,
    );
    canvas.drawCircle(ringThumb, 10, Paint()..color = Colors.white);
    canvas.drawCircle(ringThumb, 7, Paint()..color = currentColor);
  }

  @override
  bool shouldRepaint(covariant _WheelPainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

/// Flat brightness slider matching the settings mockup: thin rounded track,
/// amber fill and a 15dp amber thumb.
class _BrightnessSlider extends StatelessWidget {
  const _BrightnessSlider({
    required this.value,
    required this.onChanged,
    required this.trackColor,
    required this.thumbColor,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final Color trackColor;
  final Color thumbColor;

  static const double _thumbRadius = 7.5;

  void _update(double dx, double width) {
    final usable = width - _thumbRadius * 2;
    if (usable <= 0) return;
    final next = ((dx - _thumbRadius) / usable).clamp(0.0, 1.0);
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      slider: true,
      value: '${(value * 100).round()}%',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _update(d.localPosition.dx, width),
            onHorizontalDragStart: (d) => _update(d.localPosition.dx, width),
            onHorizontalDragUpdate: (d) => _update(d.localPosition.dx, width),
            child: SizedBox(
              width: width,
              height: 24,
              child: CustomPaint(
                painter: _SliderPainter(
                  value: value,
                  trackColor: trackColor,
                  activeColor: thumbColor,
                  thumbColor: thumbColor,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SliderPainter extends CustomPainter {
  const _SliderPainter({
    required this.value,
    required this.trackColor,
    required this.activeColor,
    required this.thumbColor,
  });

  final double value;
  final Color trackColor;
  final Color activeColor;
  final Color thumbColor;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    const trackHeight = 7.0;
    const thumbRadius = _BrightnessSlider._thumbRadius;
    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, centerY - trackHeight / 2, size.width, trackHeight),
      const Radius.circular(trackHeight / 2),
    );
    canvas.drawRRect(track, Paint()..color = trackColor);

    final usable = math.max(0.0, size.width - thumbRadius * 2);
    final clamped = value.clamp(0.0, 1.0);
    final thumbX = thumbRadius + usable * clamped;
    if (clamped > 0) {
      canvas.save();
      canvas.clipRRect(track);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, thumbX, size.height),
        Paint()..color = activeColor,
      );
      canvas.restore();
    }
    canvas.drawCircle(
      Offset(thumbX, centerY),
      thumbRadius,
      Paint()..color = thumbColor,
    );
  }

  @override
  bool shouldRepaint(covariant _SliderPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.thumbColor != thumbColor;
}
