import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/haptics.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import 'pressable_scale.dart';

/// Opens the hidden color customization menu (double-tap the home logo).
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
  ('Amber Dusk', 0xE6D5B7, 0x1E223D, 0xFFA649),
  ('Sunset', 0xF2E3D5, 0x2A1A33, 0xFF6B35),
  ('Forest', 0xE8E7D6, 0x1F2E26, 0xE76F51),
  ('Ocean', 0xE7ECF5, 0x12324A, 0x2EC4B6),
  ('Berry', 0xF5E7EE, 0x331B2E, 0xF72585),
  ('Slate', 0xECECE9, 0x212128, 0xF9844A),
];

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

  Future<void> _applyPreset((String, int, int, int) preset) async {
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

  Widget _presetTile((String, int, int, int) preset) {
    final (name, surface, panel, accent) = preset;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: PressableScale(
        pressedScale: 0.93,
        semanticLabel: 'Apply $name palette',
        onTap: () {
          Haptics.selection();
          _applyPreset(preset);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: ShapeDecoration(
                shape: Expressive.shape(20),
                shadows: Expressive.shadow(
                  scheme.onSurface,
                  alpha: 0.14,
                  blur: 14,
                  y: 6,
                  spread: -6,
                ),
              ),
              child: ClipPath(
                clipper: ShapeBorderClipper(shape: Expressive.shape(20)),
                child: Column(
                  children: [
                    ColoredBox(
                      color: Color(0xFF000000 | surface),
                      child: const SizedBox(width: 68, height: 34),
                    ),
                    ColoredBox(
                      color: Color(0xFF000000 | panel),
                      child: const SizedBox(width: 68, height: 20),
                    ),
                    ColoredBox(
                      color: Color(0xFF000000 | accent),
                      child: const SizedBox(width: 68, height: 14),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 7),
            SizedBox(
              width: 68,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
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

  Widget _swatch({
    required Color background,
    required Color foreground,
    required String label,
    required PaletteSlot slot,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isActive = _slot == slot;
    final shape = Expressive.shape(
      22,
      side: BorderSide(
        color: isActive ? scheme.primary : Colors.transparent,
        width: 3,
      ),
    );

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
          height: 80,
          decoration: ShapeDecoration(
            color: background,
            shape: shape,
            shadows: isActive
                ? Expressive.shadow(
                    background,
                    alpha: 0.45,
                    blur: 18,
                    y: 8,
                    spread: -6,
                  )
                : null,
          ),
          padding: const EdgeInsets.all(12),
          child: Stack(
            children: [
              Text(
                'Aa',
                style: TextStyle(
                  color: foreground,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  height: 1,
                ),
              ),
              if (isActive)
                Align(
                  alignment: Alignment.topRight,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: foreground,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 18,
                      color: background,
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.bottomLeft,
                child: Text(
                  label,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required PaletteSlot slot,
  }) {
    final error = _invalid[slot] == true;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.visiblePassword,
        maxLength: 7,
        style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.6),
        inputFormatters: [
          TextInputFormatter.withFunction(
            (oldValue, newValue) =>
                newValue.copyWith(text: newValue.text.toUpperCase()),
          ),
        ],
        textCapitalization: TextCapitalization.characters,
        onChanged: (value) => _onChanged(slot, value),
        decoration: InputDecoration(
          labelText: label,
          prefixText: '#',
          counterText: '',
          errorText: error ? 'Enter 6 hex digits (RRGGBB), e.g. FF4921' : null,
          filled: true,
          fillColor: scheme.surfaceContainerHigh,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 18,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: scheme.outlineVariant),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: scheme.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(color: scheme.primary, width: 2),
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String text) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shape = RoundedSuperellipseBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(36)),
    );

    return Listener(
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerEnd,
      onPointerCancel: _handlePointerEnd,
      child: Container(
        decoration: ShapeDecoration(
          shape: shape,
          // Same tonal wash as the reader's floating panels: lit from the top,
          // settling into the container color.
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              colorScheme.surfaceContainerLow,
              Color.lerp(
                colorScheme.surfaceContainerLow,
                colorScheme.surfaceContainerHigh,
                0.7,
              )!,
            ],
          ),
          shadows: [
            BoxShadow(
              color: palette.navy.withValues(alpha: isDark ? 0.6 : 0.22),
              blurRadius: 40,
              offset: const Offset(0, -10),
              spreadRadius: -12,
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                22,
                12,
                22,
                20 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: SingleChildScrollView(
                controller: _scrollController,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 5,
                        decoration: BoxDecoration(
                          color: colorScheme.outlineVariant,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: ShapeDecoration(
                            shape: Expressive.shape(17),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color.lerp(
                                  palette.amber,
                                  const Color(0xFFFFFFFF),
                                  0.16,
                                )!,
                                Color.lerp(palette.amber, palette.navy, 0.14)!,
                              ],
                            ),
                            shadows: Expressive.shadow(
                              palette.amber,
                              alpha: 0.34,
                              blur: 16,
                              y: 7,
                              spread: -4,
                            ),
                          ),
                          child: Icon(
                            Icons.palette_rounded,
                            color: palette.navy,
                            size: 26,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Customize colors',
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Tap a swatch, then pick a hue.',
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          color: colorScheme.surfaceContainerHighest,
                          shape: Expressive.shape(16),
                          clipBehavior: Clip.antiAlias,
                          child: IconButton(
                            onPressed: () {
                              Haptics.tap();
                              _reset();
                            },
                            tooltip: 'Reset to defaults',
                            icon: const Icon(Icons.restart_alt_rounded),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    _sectionLabel('COLORS'),
                    // Slot selector: tap a big swatch to edit it with the wheel.
                    Row(
                      children: [
                        _swatch(
                          background: palette.tan,
                          foreground: palette.navy,
                          label: 'Surface',
                          slot: PaletteSlot.tan,
                        ),
                        const SizedBox(width: 8),
                        _swatch(
                          background: palette.navy,
                          foreground: palette.tan,
                          label: 'Panels',
                          slot: PaletteSlot.navy,
                        ),
                        const SizedBox(width: 8),
                        _swatch(
                          background: palette.amber,
                          foreground: palette.navy,
                          label: 'Accent',
                          slot: PaletteSlot.amber,
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Center(
                      child: _ColorWheel(hsv: _hsv, onChanged: _applyWheel),
                    ),
                    Row(
                      children: [
                        const SizedBox(width: 2),
                        Text(
                          'Brightness',
                          style: textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: _hsv.value,
                            onChanged: _applyHsvValue,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _sectionLabel('PRESETS'),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      child: Row(
                        children: [
                          for (final preset in _presets) _presetTile(preset),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    _sectionLabel('HEX VALUES'),
                    _field(
                      label: 'Surface',
                      controller: _surface,
                      slot: PaletteSlot.tan,
                    ),
                    _field(
                      label: 'Panels',
                      controller: _panel,
                      slot: PaletteSlot.navy,
                    ),
                    _field(
                      label: 'Accent',
                      controller: _accent,
                      slot: PaletteSlot.amber,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Applies instantly and is saved for next launch.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (widget.onCheckForUpdates != null) ...[
                      SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Haptics.tap();
                            final check = widget.onCheckForUpdates;
                            Navigator.of(context).pop();
                            check?.call();
                          },
                          icon: const Icon(
                            Icons.system_update_rounded,
                            size: 20,
                          ),
                          label: const Text(
                            'Check for updates',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          Expressive.radiusSmall,
                        ),
                        boxShadow: Expressive.shadow(
                          palette.amber,
                          alpha: 0.36,
                          blur: 22,
                          y: 10,
                          spread: -6,
                        ),
                      ),
                      child: SizedBox(
                        height: 58,
                        child: FilledButton(
                          onPressed: () {
                            Haptics.tap();
                            Navigator.of(context).pop();
                          },
                          child: const Text('Done'),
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
/// it (white center, full-strength color edge), with a thumb at the current
/// selection. Dragging anywhere updates the active slot instantly.
class _ColorWheel extends StatelessWidget {
  const _ColorWheel({required this.hsv, required this.onChanged});

  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  static const double _size = 182;
  static const double _ringThickness = 26;

  void _handlePosition(Offset local, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final dx = local.dx - center.dx;
    final dy = local.dy - center.dy;
    final distance = math.sqrt(dx * dx + dy * dy);
    final diskRadius = (size.width / 2) - _ringThickness - 2;

    double hue = hsv.hue;
    double saturation = hsv.saturation;

    if (distance > diskRadius + _ringThickness / 2) {
      final angle =
          (math.atan2(dy, dx) + math.pi / 2 + 2 * math.pi) % (2 * math.pi);
      hue = angle / (2 * math.pi) * 360.0;
      saturation = 1.0;
    } else {
      saturation = (distance / diskRadius).clamp(0.0, 1.0);
    }

    onChanged(HSVColor.fromAHSV(1.0, hue, saturation, hsv.value));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanDown: (d) =>
          _handlePosition(d.localPosition, const Size(_size, _size)),
      onPanStart: (d) =>
          _handlePosition(d.localPosition, const Size(_size, _size)),
      onPanUpdate: (d) =>
          _handlePosition(d.localPosition, const Size(_size, _size)),
      onTapDown: (d) =>
          _handlePosition(d.localPosition, const Size(_size, _size)),
      child: CustomPaint(
        size: const Size(_size, _size),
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
    const steps = 180;

    // Hue ring: 180 wedges, each a flat hue.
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
        (2 * math.pi / steps) + 0.03,
        false,
        ringPaint,
      );
    }

    // Inner disk: saturation ramp for the current hue.
    final diskRadius = radius - ringThickness - 2;
    final diskCenter = center;
    final diskPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.white,
          HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor(),
        ],
      ).createShader(Rect.fromCircle(center: diskCenter, radius: diskRadius));
    canvas.drawCircle(diskCenter, diskRadius, diskPaint);

    // Thumb at the current selection.
    final angle = hsv.hue / 360.0 * 2 * math.pi - math.pi / 2;
    final isOnRing = hsv.saturation >= 0.98;
    final thumbRadius = isOnRing ? ringRadius : diskRadius * hsv.saturation;
    final thumb =
        Offset(math.cos(angle) * thumbRadius, math.sin(angle) * thumbRadius) +
        center;
    final thumbPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawCircle(thumb, 8, thumbPaint);
    canvas.drawCircle(
      thumb,
      8,
      Paint()..color = HSVColor.fromAHSV(1, hsv.hue, 1, hsv.value).toColor(),
    );
  }

  @override
  bool shouldRepaint(covariant _WheelPainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}
