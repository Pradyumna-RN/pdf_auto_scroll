import 'dart:math' as math;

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
          Positioned.fill(child: ColoredBox(color: colorScheme.surface)),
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
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    // Double-tap "Autoscroll" text to open the hidden palette menu.
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: () {
                        Haptics.tap();
                        showPaletteSheet(
                          context,
                          onCheckForUpdates: () =>
                              _checkForUpdate(manual: true),
                        );
                      },
                      child: Text(
                        'Autoscroll',
                        style: textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -1.2,
                          fontSize: 34,
                          height: 1.05,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_update != null) ...[
                  const SizedBox(height: 14),
                  UpdateBanner(
                    update: _update!,
                    onTap: _showUpdateSheet,
                    onDismiss: () => setState(() => _update = null),
                  ),
                ],
                const SizedBox(height: 26),
                Selector<
                  PdfViewerProvider,
                  ({
                    String? path,
                    String name,
                    int page,
                    int pageCount,
                    double progress,
                  })
                >(
                  selector: (_, provider) => (
                    path: provider.recentPath,
                    name: provider.recentFileName,
                    page: provider.recentPage,
                    pageCount: provider.recentPageCount,
                    progress: provider.recentProgress,
                  ),
                  builder: (context, recent, _) {
                    final hasDocument = recent.path != null;
                    return _RecentCard(
                      name: recent.name,
                      hasDocument: hasDocument,
                      page: recent.page,
                      pageCount: recent.pageCount,
                      progress: recent.progress,
                      onOpen: hasDocument
                          ? () => _openReader(path: recent.path)
                          : _pickAndOpen,
                    );
                  },
                ),
                const SizedBox(height: 24),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: Expressive.shadow(
                      palette.amber,
                      alpha: 0.34,
                      blur: 24,
                      y: 10,
                      spread: -6,
                    ),
                  ),
                  child: SizedBox(
                    height: 62,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.amber,
                        foregroundColor: palette.navy,
                        disabledBackgroundColor: palette.amber.withValues(
                          alpha: 0.5,
                        ),
                        disabledForegroundColor: palette.navy,
                        shape: const StadiumBorder(),
                        padding: EdgeInsets.zero,
                        textStyle: textTheme.titleMedium?.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      onPressed: _picking
                          ? null
                          : () {
                              Haptics.tap();
                              _pickAndOpen();
                            },
                      icon: _picking
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: palette.navy,
                              ),
                            )
                          : Icon(
                              Icons.folder_outlined,
                              size: 24,
                              color: palette.navy,
                            ),
                      label: Text(_picking ? 'Opening…' : 'Open PDF'),
                    ),
                  ),
                ),
                const SizedBox(height: 30),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    'Reading controls',
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.6,
                      fontSize: 22,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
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
    required this.page,
    required this.pageCount,
    required this.progress,
    required this.onOpen,
  });

  final String name;
  final bool hasDocument;
  final int page;
  final int pageCount;
  final double progress;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Warm near-black card with a muted tan rim, derived from the palette.
    final cardColor = Color.lerp(palette.navy, palette.tan, 0.055)!;
    final rimColor = Color.lerp(palette.navy, palette.tan, 0.46)!;
    final trackColor = Color.lerp(palette.navy, palette.tan, 0.22)!;
    final metaColor = Color.lerp(palette.tan, palette.navy, 0.22)!;

    final shape = Expressive.shape(
      Expressive.radiusLarge,
      side: BorderSide(color: rimColor, width: 1.5),
    );
    final clipShape = Expressive.shape(Expressive.radiusLarge);
    final showProgress = hasDocument && pageCount > 0;

    return Container(
      decoration: ShapeDecoration(
        shape: shape,
        color: cardColor,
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
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: palette.amber,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    hasDocument ? 'Recent' : 'Start here',
                    style: textTheme.labelLarge?.copyWith(
                      color: palette.navy,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      letterSpacing: 0,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  hasDocument ? name : 'No recent document',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.headlineMedium?.copyWith(
                    color: palette.tan,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.8,
                    fontSize: 30,
                    height: 1.1,
                  ),
                ),
                if (showProgress) ...[
                  const SizedBox(height: 18),
                  _ProgressWave(
                    progress: progress,
                    active: palette.amber,
                    track: trackColor,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        'Page $page of $pageCount',
                        style: textTheme.bodyMedium?.copyWith(
                          color: metaColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${(progress.clamp(0.0, 1.0) * 100).round()}%',
                        style: textTheme.bodyMedium?.copyWith(
                          color: metaColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ] else if (!hasDocument) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Any PDF you open lands here, ready to resume.',
                    style: textTheme.bodySmall?.copyWith(color: metaColor),
                  ),
                ],
                const SizedBox(height: 22),
                Row(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: palette.amber,
                        boxShadow: Expressive.shadow(
                          palette.amber,
                          alpha: 0.32,
                          blur: 20,
                          y: 8,
                          spread: -6,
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
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        hasDocument ? 'Resume reading' : 'Choose a PDF',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleLarge?.copyWith(
                          color: palette.tan,
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                        ),
                      ),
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

/// Reading-progress bar: completed part is an amber wave, the rest a straight
/// muted track.
class _ProgressWave extends StatelessWidget {
  const _ProgressWave({
    required this.progress,
    required this.active,
    required this.track,
  });

  final double progress;
  final Color active;
  final Color track;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 12,
      width: double.infinity,
      child: CustomPaint(
        painter: _ProgressWavePainter(
          progress: progress,
          active: active,
          track: track,
        ),
      ),
    );
  }
}

class _ProgressWavePainter extends CustomPainter {
  const _ProgressWavePainter({
    required this.progress,
    required this.active,
    required this.track,
  });

  final double progress;
  final Color active;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    const stroke = 4.0;
    final w = size.width;
    final p = progress.clamp(0.0, 1.0);
    final waveW = w * p;

    if (p > 0.001) {
      final paint = Paint()
        ..color = active
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      const wavelength = 26.0;
      const amp = 3.5;
      final steps = (waveW / 2).ceil().clamp(2, 400);
      final path = Path();
      for (var i = 0; i <= steps; i++) {
        final x = waveW * i / steps;
        final y = cy - amp * math.sin(x * 2 * math.pi / wavelength);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, paint);
    }

    final startX = p > 0.001 ? (waveW + 8).clamp(0.0, w) : 0.0;
    if (startX < w) {
      final linePaint = Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(startX, cy), Offset(w, cy), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ProgressWavePainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.active != active ||
        oldDelegate.track != track;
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
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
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
                            'Speed',
                            style: textTheme.labelLarge?.copyWith(
                              color: palette.navy.withValues(alpha: 0.72),
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              letterSpacing: 0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              provider.speedLabel,
                              maxLines: 1,
                              style: textTheme.headlineLarge?.copyWith(
                                color: palette.navy,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -1.8,
                                fontSize: 44,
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
                              'Pace',
                              style: textTheme.labelLarge?.copyWith(
                                color: palette.navy.withValues(alpha: 0.72),
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                letterSpacing: 0,
                              ),
                            ),
                            const SizedBox(height: 3),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                provider.paceLabel,
                                maxLines: 1,
                                style: textTheme.titleLarge?.copyWith(
                                  color: palette.navy,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 21,
                                  letterSpacing: -0.3,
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
                    inactiveTrackColor: palette.navy.withValues(alpha: 0.2),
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
                      if (i > 0) const SizedBox(width: 8),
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
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? palette.navy
              : Color.lerp(palette.amber, palette.navy, 0.065),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          _label,
          maxLines: 1,
          textAlign: TextAlign.center,
          style: textTheme.labelLarge?.copyWith(
            color: selected ? palette.tan : palette.navy,
            fontWeight: FontWeight.w800,
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}
