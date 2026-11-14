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

  @override
  void initState() {
    super.initState();
    final palette = context.read<PaletteController>().palette;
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
    }
  }

  Future<void> _reset() async {
    await context.read<PaletteController>().reset();
    _surface.text = PaletteController.toHex(Palette.defaults.tan);
    _panel.text = PaletteController.toHex(Palette.defaults.navy);
    _accent.text = PaletteController.toHex(Palette.defaults.amber);
    setState(() {
      for (final slot in _invalid.keys) {
        _invalid[slot] = false;
      }
    });
  }

  Widget _swatch({
    required Color background,
    required Color foreground,
    required String label,
  }) {
    return Expanded(
      child: Container(
        height: 96,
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
    );
  }
}
