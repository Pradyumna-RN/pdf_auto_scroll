import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/pdf_viewer_provider.dart';
import '../services/app_update_service.dart';
import '../services/haptics.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import '../widgets/palette_sheet.dart';
import '../widgets/pressable_scale.dart';
import '../widgets/update_prompt.dart';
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
  AppUpdate? _update;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _provider = context.read<PdfViewerProvider>();
    _provider.addListener(_handleProviderChanged);
    // Handle a document that was handed to the app before this screen existed.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _handleProviderChanged(),
    );
    _autoCheckForUpdate();
  }

  @override
  void dispose() {
    _provider.removeListener(_handleProviderChanged);
    super.dispose();
  }

  Future<void> _autoCheckForUpdate() async {
    if (!AppUpdateService.enabled) return;
    // Let the first frame settle before touching the network.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    await _checkForUpdate();
  }

  Future<void> _checkForUpdate({bool manual = false}) async {
    if (_checkingUpdate) return;
    if (manual) Haptics.tap();
    setState(() => _checkingUpdate = true);
    try {
      final update = await AppUpdateService.check();
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _update = update;
      });
      if (!manual) return;
      if (update != null) {
        await _showUpdateSheet();
      } else {
        final current = await AppUpdateService.currentVersion();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Autoscroll is up to date (v$current)')),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _checkingUpdate = false);
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not reach GitHub. Check your connection and try again.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _showUpdateSheet() async {
    final update = _update;
    if (update == null) return;
    final current = await AppUpdateService.currentVersion();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => UpdateSheet(update: update, currentVersion: current),
    );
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
          // The home screen backs the status bar with the Panels color. The
          // reader deliberately does not: there the document runs underneath.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.paddingOf(context).top,
            child: IgnorePointer(child: ColoredBox(color: palette.navy)),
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
                      onDoubleTap: () {
                        Haptics.tap();
                        showPaletteSheet(
                          context,
                          onCheckForUpdates: () =>
                              _checkForUpdate(manual: true),
                        );
                      },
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
                if (_update != null) ...[
                  const SizedBox(height: 14),
                  UpdateBanner(
                    update: _update!,
                    onTap: _showUpdateSheet,
                    onDismiss: () => setState(() => _update = null),
                  ),
                ],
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
                      onPressed: _picking
                          ? null
                          : () {
                              Haptics.tap();
                              _pickAndOpen();
                            },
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
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shape = Expressive.shape(
      Expressive.radiusLarge,
      // A faint paper-toned rim separates the navy card from the surface and
      // keeps the silhouette crisp against the matching shadow.
      side: BorderSide(
        color: Color.lerp(palette.navy, palette.tan, isDark ? 0.22 : 0.34)!,
        width: 2,
      ),
    );
    // Material paints a shape's side as well, so it gets the rim-less version:
    // the border is drawn once, by the outer decoration.
    final clipShape = Expressive.shape(Expressive.radiusLarge);

    return Container(
      decoration: ShapeDecoration(
        shape: shape,
        // Solid navy: the card's hierarchy comes from its weight and shadow,
        // not a fill gradient.
        color: palette.navy,
        shadows: Expressive.floatingShadow(
          palette.navy,
          alpha: isDark ? 0.6 : 0.22,
          blur: 30,
          y: 14,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        shape: clipShape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            Haptics.tap();
            onOpen();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: palette.amber,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        hasDocument ? 'RECENT' : 'START HERE',
                        style: textTheme.labelSmall?.copyWith(
                          color: palette.navy,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      hasDocument
                          ? Icons.arrow_outward_rounded
                          : Icons.folder_open_rounded,
                      size: 19,
                      color: palette.tanMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  hasDocument ? name : 'No recent document',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleLarge?.copyWith(
                    color: palette.tan,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.4,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  hasDocument
                      ? 'Pick up exactly where you stopped reading.'
                      : 'Any PDF you open lands here, ready to resume.',
                  style: textTheme.bodySmall?.copyWith(color: palette.tanMuted),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 50,
                      height: 50,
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
                          blur: 18,
                          y: 7,
                          spread: -5,
                        ),
                      ),
                      child: Icon(
                        hasDocument
                            ? Icons.play_arrow_rounded
                            : Icons.add_rounded,
                        color: palette.navy,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        hasDocument ? 'Resume reading' : 'Choose a PDF',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall?.copyWith(
                          color: palette.tan,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: palette.tanMuted,
                      size: 24,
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
                    // One tick per quarter step: the slider feels notched
                    // rather than smooth, and matches the preset chips.
                    onChanged: (value) {
                      final before = (provider.speed * 4).round();
                      provider.setSpeed(value);
                      if ((value * 4).round() != before) {
                        Haptics.selection();
                      }
                    },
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
      onTap: () {
        Haptics.selection();
        onTap();
      },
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
