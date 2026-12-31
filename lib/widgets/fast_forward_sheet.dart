import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/pdf_viewer_provider.dart';
import '../services/haptics.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import 'pressable_scale.dart';

/// Opens the fast-forward speed picker and returns the chosen speed, or null
/// when the sheet is dismissed without a selection.
Future<double?> showFastForwardSheet(
  BuildContext context, {
  required double selectedSpeed,
}) {
  return showModalBottomSheet<double>(
    context: context,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => FastForwardSheet(selectedSpeed: selectedSpeed),
  );
}

/// Bottom sheet with every fast-forward speed from 1x to 20x. Tapping a speed
/// applies it and closes the sheet.
class FastForwardSheet extends StatelessWidget {
  const FastForwardSheet({super.key, required this.selectedSpeed});

  final double selectedSpeed;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final colors = _FastForwardColors.from(palette);
    final sheetShape = RoundedSuperellipseBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(44)),
    );

    return Container(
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
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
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
                const SizedBox(height: 14),
                Text(
                  'Fast-forward',
                  style: TextStyle(
                    color: colors.text,
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.7,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Choose how fast the fast-forward button scrolls.',
                  style: TextStyle(
                    color: colors.meta,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    const spacing = 8.0;
                    const columns = 5;
                    final tileWidth =
                        (constraints.maxWidth - spacing * (columns - 1)) /
                        columns;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (final speed in PdfViewerProvider.fastForwardSpeeds)
                          _SpeedTile(
                            speed: speed,
                            width: tileWidth,
                            selected: (selectedSpeed - speed).abs() < 0.005,
                            colors: colors,
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedTile extends StatelessWidget {
  const _SpeedTile({
    required this.speed,
    required this.width,
    required this.selected,
    required this.colors,
  });

  final double speed;
  final double width;
  final bool selected;
  final _FastForwardColors colors;

  @override
  Widget build(BuildContext context) {
    final label = '${speed.round()}×';
    return SizedBox(
      width: width,
      height: 56,
      child: PressableScale(
        pressedScale: 0.92,
        semanticLabel: 'Set fast-forward speed to $label',
        onTap: () {
          Haptics.selection();
          Navigator.of(context).pop(speed);
        },
        child: Container(
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            shape: Expressive.shape(
              18,
              side: selected
                  ? BorderSide(color: colors.amber, width: 2)
                  : BorderSide.none,
            ),
            color: selected ? colors.navy : colors.button,
          ),
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: selected ? colors.tan : colors.text,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              height: 1.0,
            ),
          ),
        ),
      ),
    );
  }
}

class _FastForwardColors {
  const _FastForwardColors({
    required this.sheet,
    required this.meta,
    required this.button,
    required this.handle,
    required this.text,
    required this.amber,
    required this.navy,
    required this.tan,
  });

  factory _FastForwardColors.from(Palette palette) {
    Color mix(double t) => Color.lerp(palette.navy, palette.tan, t)!;
    return _FastForwardColors(
      sheet: mix(0.05),
      meta: Color.lerp(palette.tan, palette.navy, 0.22)!,
      button: mix(0.17),
      handle: mix(0.30),
      text: Color.lerp(palette.tan, Colors.white, 0.05)!,
      amber: palette.amber,
      navy: palette.navy,
      tan: palette.tan,
    );
  }

  final Color sheet;
  final Color meta;
  final Color button;
  final Color handle;
  final Color text;
  final Color amber;
  final Color navy;
  final Color tan;
}
