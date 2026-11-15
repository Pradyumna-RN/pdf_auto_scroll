import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/pdf_viewer_provider.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import '../widgets/palette_sheet.dart';
import '../widgets/pressable_scale.dart';
import 'pdf_viewer_screen.dart';

/// Landing screen: recent document, open action and reading controls.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final PdfViewerProvider _provider;
  int _seenExternalRevision = 0;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _provider = context.read<PdfViewerProvider>();
    _provider.addListener(_handleProviderChanged);
    // Handle a document that was handed to the app before this screen existed.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _handleProviderChanged(),
    );
  }

  @override
  void dispose() {
    _provider.removeListener(_handleProviderChanged);
    super.dispose();
  }

  void _handleProviderChanged() {
    if (!mounted) return;
    final revision = _provider.externalOpenRevision;
    if (revision == _seenExternalRevision) return;
    _seenExternalRevision = revision;

    if (ModalRoute.of(context)?.isCurrent != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openReader();
    });
  }

  Future<void> _openReader({String? path}) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PdfViewerScreen(initialPath: path),
      ),
    );
  }

  Future<void> _pickAndOpen() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      final path = file?.path;
      if (path == null) return;
      _openReader(path: path);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open the file picker: $error')),
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    colorScheme.surface,
                    Color.lerp(
                      colorScheme.surface,
                      colorScheme.surfaceContainerLow,
                      0.65,
                    )!,
                  ],
                ),
              ),
            ),
          ),
          // Warm halo behind the header: a single soft radial wash, no noise.
          Positioned(
            top: -150,
            right: -110,
            child: IgnorePointer(
              child: Container(
                width: 360,
                height: 360,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      palette.amber.withValues(alpha: 0.26),
                      palette.amber.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
              children: [
                Row(
                  children: [
                    // Nudged right a touch so the tile reads as aligned.
                    const SizedBox(width: 6),
                    // Double-tap the logo to open the hidden palette menu.
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: () => showPaletteSheet(context),
                      child: Container(
                        width: 56,
                        height: 56,
                        decoration: ShapeDecoration(
                          shape: Expressive.shape(18),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Color.lerp(
                                palette.amber,
                                const Color(0xFFFFFFFF),
                                0.14,
                              )!,
                              Color.lerp(palette.amber, palette.navy, 0.14)!,
                            ],
                          ),
                          shadows: Expressive.shadow(
                            palette.amber,
                            alpha: 0.38,
                            blur: 18,
                            y: 8,
                            spread: -4,
                          ),
                        ),
                        child: Icon(
                          Icons.auto_stories_rounded,
                          color: palette.navy,
                          size: 30,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Autoscroll',
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.7,
                              fontSize: 24,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'HANDS-FREE READING',
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 30),
                Text(
                  'Read\nhands-free.',
                  style: textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    height: 0.98,
                    letterSpacing: -1.4,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'One page every minute, at any pace you like. '
                  'The page moves, you read.',
                  style: textTheme.bodyLarge?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 24),
                Selector<PdfViewerProvider, ({String? path, String name})>(
                  selector: (_, provider) => (
                    path: provider.recentPath,
                    name: provider.recentFileName,
                  ),
                  builder: (context, recent, _) {
                    final hasDocument = recent.path != null;
                    return _RecentCard(
                      name: recent.name,
                      hasDocument: hasDocument,
                      onOpen: hasDocument
                          ? () => _openReader(path: recent.path)
                          : _pickAndOpen,
                    );
                  },
                ),
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      Expressive.radiusMedium,
                    ),
                    boxShadow: Expressive.shadow(
                      palette.amber,
                      alpha: 0.34,
                      blur: 24,
                      y: 10,
                      spread: -6,
                    ),
                  ),
                  child: SizedBox(
                    height: 60,
                    child: FilledButton.icon(
                      onPressed: _picking ? null : _pickAndOpen,
                      icon: _picking
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.folder_open_rounded, size: 22),
                      label: Text(_picking ? 'Opening…' : 'Open PDF'),
                    ),
                  ),
                ),
                const SizedBox(height: 34),
                Row(
                  children: [
                    Text(
                      'Reading controls',
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: palette.amber,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const _SpeedCard(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({
    required this.name,
    required this.hasDocument,
    required this.onOpen,
  });

  final String name;
  final bool hasDocument;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shape = Expressive.shape(Expressive.radiusXLarge);

    return Container(
      decoration: ShapeDecoration(
        shape: shape,
        // Navy warmed toward the paper tone at the far corner, so the card
        // reads as a lit block instead of a flat rectangle.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(palette.navy, palette.tan, 0.02)!,
            Color.lerp(palette.navy, palette.tan, 0.14)!,
          ],
        ),
        shadows: Expressive.floatingShadow(
          palette.navy,
          alpha: isDark ? 0.6 : 0.22,
          blur: 34,
          y: 16,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: palette.amber,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        hasDocument ? 'RECENT' : 'START HERE',
                        style: textTheme.labelSmall?.copyWith(
                          color: palette.navy,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      hasDocument
                          ? Icons.arrow_outward_rounded
                          : Icons.folder_open_rounded,
                      size: 20,
                      color: palette.tanMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  hasDocument ? name : 'No recent document',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.headlineSmall?.copyWith(
                    color: palette.tan,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  hasDocument
                      ? 'Pick up exactly where you stopped reading.'
                      : 'Any PDF you open lands here, ready to resume.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: palette.tanMuted,
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(
                              palette.amber,
                              const Color(0xFFFFFFFF),
                              0.14,
                            )!,
                            Color.lerp(palette.amber, palette.navy, 0.12)!,
                          ],
                        ),
                        boxShadow: Expressive.shadow(
                          palette.amber,
                          alpha: 0.36,
                          blur: 20,
                          y: 8,
                          spread: -5,
                        ),
                      ),
                      child: Icon(
                        hasDocument
                            ? Icons.play_arrow_rounded
                            : Icons.add_rounded,
                        color: palette.navy,
                        size: 32,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        hasDocument ? 'Resume reading' : 'Choose a PDF',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          color: palette.tan,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: palette.tanMuted,
                      size: 26,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedCard extends StatelessWidget {
  const _SpeedCard();

  static const List<double> _presets = <double>[0.5, 1, 1.5, 2, 3];

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    return Consumer<PdfViewerProvider>(
      builder: (context, provider, _) {
        return Material(
          color: palette.amber,
          shape: Expressive.shape(Expressive.radiusXLarge),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'SPEED',
                          style: textTheme.labelSmall?.copyWith(
                            color: palette.navy.withValues(alpha: 0.62),
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.8,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          provider.speedLabel,
                          style: textTheme.displaySmall?.copyWith(
                            color: palette.navy,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.8,
                            height: 1,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'PACE',
                          style: textTheme.labelSmall?.copyWith(
                            color: palette.navy.withValues(alpha: 0.62),
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.8,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          provider.paceLabel,
                          style: textTheme.labelLarge?.copyWith(
                            color: palette.navy,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: palette.navy,
                    inactiveTrackColor: palette.navy.withValues(alpha: 0.18),
                    thumbColor: palette.navy,
                  ),
                  child: Slider(
                    value: provider.speed,
                    min: PdfViewerProvider.minSpeed,
                    max: PdfViewerProvider.maxSpeed,
                    divisions: 75,
                    label: provider.speedLabel,
                    onChanged: provider.setSpeed,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in _presets)
                      _SpeedPreset(
                        value: preset,
                        selected: (provider.speed - preset).abs() < 0.005,
                        onTap: () => provider.setSpeed(preset),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SpeedPreset extends StatelessWidget {
  const _SpeedPreset({
    required this.value,
    required this.selected,
    required this.onTap,
  });

  final double value;
  final bool selected;
  final VoidCallback onTap;

  String get _label =>
      value == value.roundToDouble() ? '${value.toInt()}×' : '$value×';

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    return PressableScale(
      onTap: onTap,
      semanticLabel: 'Set speed to $_label',
      pressedScale: 0.94,
      child: AnimatedContainer(
        duration: Expressive.settleDuration,
        curve: Expressive.settle,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? palette.navy : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? palette.navy
                : palette.navy.withValues(alpha: 0.32),
          ),
        ),
        child: Text(
          _label,
          style: textTheme.labelLarge?.copyWith(
            color: selected ? palette.tan : palette.navy,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}
