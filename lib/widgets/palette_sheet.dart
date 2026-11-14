import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../theme/palette.dart';

/// Opens the hidden color customization menu (double-tap the home logo).
Future<void> showPaletteSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ChangeNotifierProvider.value(
      value: context.read<PaletteController>(),
      child: const PaletteSheet(),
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
  const PaletteSheet({super.key});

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
    _surface.dispose();
    _panel.dispose();
    _accent.dispose();
    super.dispose();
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
    setState(() => _hsv = next);
    context.read<PaletteController>().setColor(_slot, next.toColor());
    _syncFields();
  }

  void _applyHsvValue(double value) {
    _applyWheel(_hsv.withValue(value));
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
      padding: const EdgeInsets.only(right: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _applyPreset(preset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                width: 64,
                height: 64,
                child: Column(
                  children: [
                    ColoredBox(
                      color: Color(0xFF000000 | surface),
                      child: const SizedBox(width: 64, height: 32),
                    ),
                    ColoredBox(
                      color: Color(0xFF000000 | panel),
                      child: const SizedBox(width: 64, height: 19),
                    ),
                    ColoredBox(
                      color: Color(0xFF000000 | accent),
                      child: const SizedBox(width: 64, height: 13),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: 64,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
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
  }) {
    return Expanded(
      child: Container(
        height: 76,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.all(12),
        alignment: Alignment.bottomLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              'Aa',
              style: TextStyle(
                color: foreground,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
          ],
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
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.visiblePassword,
        maxLength: 7,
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
          fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _followChip(StatusBarFollow follow) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final controller = context.watch<PaletteController>();
    final active = controller.follow == follow;

    const labels = {
      StatusBarFollow.surface: 'Surface',
      StatusBarFollow.panels: 'Panels',
      StatusBarFollow.accent: 'Accent',
    };

    return GestureDetector(
      key: ValueKey('follow-$follow'),
      behavior: HitTestBehavior.opaque,
      onTap: () => context.read<PaletteController>().setFollow(follow),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(
          color: active
              ? scheme.primary.withValues(alpha: 0.15)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? scheme.primary : scheme.outlineVariant,
            width: active ? 2 : 1,
          ),
        ),
        child: Text(
          labels[follow]!,
          style: textTheme.labelSmall?.copyWith(
            color: active ? scheme.onSurface : scheme.onSurfaceVariant,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _slotChip(PaletteSlot slot) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final active = _slot == slot;
    final color = _colorOf(slot, palette);

    const labels = {
      PaletteSlot.tan: 'Surface',
      PaletteSlot.navy: 'Panels',
      PaletteSlot.amber: 'Accent',
    };

    return GestureDetector(
      key: ValueKey('slot-$slot'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectSlot(slot),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: 0.20) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: active ? color : scheme.outlineVariant,
            width: active ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outline, width: 1),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              labels[slot]!,
              style: textTheme.labelMedium?.copyWith(
                color: active ? scheme.onSurface : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    return Material(
      color: colorScheme.surfaceContainerLow,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Customize colors',
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _reset,
                      tooltip: 'Reset to defaults',
                      icon: const Icon(Icons.restart_alt_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                // Live palette preview.
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Row(
                    children: [
                      _swatch(
                        background: palette.tan,
                        foreground: palette.navy,
                        label: 'Surface',
                      ),
                      const SizedBox(width: 6),
                      _swatch(
                        background: palette.navy,
                        foreground: palette.tan,
                        label: 'Panels',
                      ),
                      const SizedBox(width: 6),
                      _swatch(
                        background: palette.amber,
                        foreground: palette.navy,
                        label: 'Accent',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // Slot selector: choose which of the three colors to edit.
                Row(
                  children: [
                    for (final slot in PaletteSlot.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _slotChip(slot),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Center(
                  child: _ColorWheel(hsv: _hsv, onChanged: _applyWheel),
                ),
                Row(
                  children: [
                    const SizedBox(width: 4),
                    Text(
                      'Brightness',
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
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
                const SizedBox(height: 10),
                Row(
                  children: [
                    const SizedBox(width: 4),
                    Text(
                      'Status bar',
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Wrap(
                        spacing: 6,
                        children: [
                          for (final follow in StatusBarFollow.values)
                            _followChip(follow),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Presets',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      for (final preset in _presets) _presetTile(preset),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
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
                const SizedBox(height: 14),
                Text(
                  'Applies instantly and is saved for next launch.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Done'),
                ),
              ],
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
