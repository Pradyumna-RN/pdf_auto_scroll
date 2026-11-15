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
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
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
                        width: 48,
                        height: 48,
                        decoration: ShapeDecoration(
                          shape: Expressive.shape(16),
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
                            blur: 16,
                            y: 7,
                            spread: -4,
                          ),
                        ),
                        child: Icon(
                          Icons.auto_stories_rounded,
                          color: palette.navy,
                          size: 26,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Autoscroll',
                            style: textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.7,
                              fontSize: 21,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'HANDS-FREE READING',
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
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
                const SizedBox(height: 12),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      Expressive.radiusMedium,
                    ),
                    boxShadow: Expressive.shadow(
                      palette.amber,
                      alpha: 0.34,
                      blur: 22,
                      y: 9,
                      spread: -6,
                    ),
                  ),
                  child: SizedBox(
                    height: 54,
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
                          : const Icon(Icons.folder_open_rounded, size: 20),
                      label: Text(_picking ? 'Opening…' : 'Open PDF'),
                    ),
                  ),
                ),
                const SizedBox(height: 26),
                Row(
                  children: [
                    Text(
                      'Reading controls',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: palette.amber,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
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
    final scheme = Theme.of(context).colorScheme;
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shape = Expressive.shape(
      28,
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.8)),
    );

    return Container(
      decoration: ShapeDecoration(
        shape: shape,
        // A paper card, not a color block: the document itself is the hero, so
        // the surface stays quiet and a navy cover plus action bar carry it.
        color: scheme.surfaceContainerLowest,
        shadows: Expressive.floatingShadow(
          palette.navy,
          alpha: isDark ? 0.55 : 0.14,
          blur: 26,
          y: 12,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _DocumentCover(hasDocument: hasDocument, palette: palette),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: palette.amber,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                hasDocument ? 'RECENT' : 'START HERE',
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            hasDocument ? name : 'No recent document',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleLarge?.copyWith(
                              color: scheme.onSurface,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.4,
                              height: 1.12,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            hasDocument
                                ? 'Pick up exactly where you stopped reading.'
                                : 'Any PDF you open lands here, ready to resume.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                PressableScale(
                  onTap: onOpen,
                  pressedScale: 0.97,
                  semanticLabel: hasDocument
                      ? 'Resume reading'
                      : 'Choose a PDF',
                  child: Container(
                    height: 50,
                    decoration: ShapeDecoration(
                      shape: Expressive.shape(16),
                      color: scheme.inverseSurface,
                      shadows: Expressive.shadow(
                        scheme.inverseSurface,
                        alpha: isDark ? 0.35 : 0.24,
                        blur: 16,
                        y: 7,
                        spread: -4,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          hasDocument
                              ? Icons.play_arrow_rounded
                              : Icons.add_rounded,
                          size: 21,
                          color: scheme.inversePrimary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          hasDocument ? 'Resume reading' : 'Choose a PDF',
                          style: textTheme.titleSmall?.copyWith(
                            color: scheme.onInverseSurface,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A miniature book cover for the recent document: navy board, amber spine and
/// the document glyph in the paper color.
class _DocumentCover extends StatelessWidget {
  const _DocumentCover({required this.hasDocument, required this.palette});

  final bool hasDocument;
  final Palette palette;

  @override
  Widget build(BuildContext context) {
    final shape = Expressive.shape(14);

    return Container(
      width: 58,
      height: 74,
      decoration: ShapeDecoration(
        shape: shape,
        shadows: Expressive.shadow(
          palette.navy,
          alpha: 0.32,
          blur: 14,
          y: 6,
          spread: -4,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(palette.navy, palette.tan, 0.10)!,
                      palette.navy,
                    ],
                  ),
                ),
              ),
            ),
            // The amber spine is the one spot of accent on the cover.
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 5,
              child: ColoredBox(color: palette.amber),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.only(left: 5),
                child: Icon(
                  hasDocument
                      ? Icons.auto_stories_rounded
                      : Icons.note_add_outlined,
                  size: 24,
                  color: palette.tan,
                ),
              ),
            ),
          ],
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
          shape: Expressive.shape(Expressive.radiusLarge),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SPEED',
                            style: textTheme.labelSmall?.copyWith(
                              color: palette.navy.withValues(alpha: 0.62),
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.6,
                            ),
                          ),
                          const SizedBox(height: 1),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              provider.speedLabel,
                              maxLines: 1,
                              style: textTheme.headlineMedium?.copyWith(
                                color: palette.navy,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -1.4,
                                height: 1,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'PACE',
                              style: textTheme.labelSmall?.copyWith(
                                color: palette.navy.withValues(alpha: 0.62),
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.6,
                              ),
                            ),
                            const SizedBox(height: 3),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                provider.paceLabel,
                                maxLines: 1,
                                style: textTheme.labelLarge?.copyWith(
                                  color: palette.navy,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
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
                const SizedBox(height: 8),
                // One row, evenly divided: the five presets always fit without
                // wrapping on narrow phones.
                Row(
                  children: [
                    for (var i = 0; i < _presets.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: _SpeedPreset(
                          value: _presets[i],
                          selected:
                              (provider.speed - _presets[i]).abs() < 0.005,
                          onTap: () => provider.setSpeed(_presets[i]),
                        ),
                      ),
                    ],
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
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? palette.navy : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? palette.navy
                : palette.navy.withValues(alpha: 0.32),
          ),
        ),
        child: Text(
          _label,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: textTheme.labelLarge?.copyWith(
            color: selected ? palette.tan : palette.navy,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
