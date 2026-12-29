import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/app_update_service.dart';
import '../services/haptics.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';

/// A compact card on the home screen announcing a newer GitHub release.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({
    super.key,
    required this.update,
    required this.onTap,
    required this.onDismiss,
  });

  final AppUpdate update;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final shape = Expressive.shape(20);

    return Container(
      decoration: ShapeDecoration(
        shape: shape,
        color: palette.navy,
        shadows: Expressive.floatingShadow(
          palette.navy,
          alpha: 0.28,
          blur: 22,
          y: 10,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            Haptics.tap();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: palette.amber,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.system_update_rounded,
                    size: 20,
                    color: palette.navy,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Update available',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: palette.tan,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Version ${update.version} is ready on GitHub',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.tan.withValues(alpha: 0.72),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss update',
                  onPressed: () {
                    Haptics.selection();
                    onDismiss();
                  },
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: palette.tan.withValues(alpha: 0.7),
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

/// Bottom sheet that describes a release, downloads its APK and starts the
/// Android package installer.
class UpdateSheet extends StatefulWidget {
  const UpdateSheet({
    super.key,
    required this.update,
    required this.currentVersion,
  });

  final AppUpdate update;
  final String currentVersion;

  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<UpdateSheet> {
  bool _downloading = false;
  bool _installing = false;
  double? _progress;
  String? _apkPath;
  String? _message;

  Future<void> _install() async {
    if (_downloading || _installing) return;
    Haptics.tap();
    if (_apkPath != null) {
      await _startInstaller();
      return;
    }
    setState(() {
      _downloading = true;
      _message = null;
      _progress = 0;
    });
    try {
      final path = await AppUpdateService.downloadApk(
        widget.update,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _progress = total > 0
                ? (received / total).clamp(0.0, 1.0).toDouble()
                : null;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _apkPath = path;
        _progress = 1;
      });
      await _startInstaller();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _progress = null;
        _message = 'Download failed. Check your connection and try again.';
      });
    }
  }

  Future<void> _startInstaller() async {
    final path = _apkPath;
    if (path == null) return;
    setState(() {
      _installing = true;
      _message = null;
    });
    try {
      final result = await AppUpdateService.installApk(path);
      if (!mounted) return;
      if (result == 'permission') {
        setState(() {
          _installing = false;
          _message =
              'Allow Autoscroll to install unknown apps in Settings, then tap '
              'Install again.';
        });
      } else {
        Navigator.of(context).pop();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _message = error.message ?? 'Could not start the installer.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _message = 'Could not start the installer.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final textTheme = Theme.of(context).textTheme;
    final muted = palette.tan.withValues(alpha: 0.72);
    final ready = _apkPath != null;
    final busy = _downloading || _installing;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.all(12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        decoration: ShapeDecoration(
          color: palette.navy,
          shape: Expressive.shape(28),
          shadows: Expressive.floatingShadow(
            palette.navy,
            alpha: 0.4,
            blur: 30,
            y: 14,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: palette.amber,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.system_update_rounded,
                    size: 22,
                    color: palette.navy,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Update available',
                        style: textTheme.titleMedium?.copyWith(
                          color: palette.tan,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'v${widget.update.version} · you have v${widget.currentVersion}',
                        style: textTheme.labelSmall?.copyWith(
                          color: muted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (widget.update.notes.isNotEmpty) ...[
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 170),
                child: SingleChildScrollView(
                  child: Text(
                    widget.update.notes,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.tan.withValues(alpha: 0.86),
                      height: 1.45,
                    ),
                  ),
                ),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _message!,
                  style: textTheme.labelSmall?.copyWith(
                    color: palette.tan,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
                ),
              ),
            ],
            if (_downloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _progress,
                  minHeight: 6,
                  backgroundColor: palette.tan.withValues(alpha: 0.16),
                  color: palette.amber,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _progress == null
                    ? 'Downloading…'
                    : 'Downloading… ${(_progress! * 100).round()}%',
                style: textTheme.labelSmall?.copyWith(
                  color: muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 52,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.amber,
                        foregroundColor: palette.navy,
                        disabledBackgroundColor: palette.amber.withValues(
                          alpha: 0.4,
                        ),
                        disabledForegroundColor: palette.navy,
                        textStyle: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                      onPressed: busy ? null : _install,
                      icon: _installing || _downloading
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: palette.navy,
                              ),
                            )
                          : Icon(
                              ready
                                  ? Icons.install_mobile_rounded
                                  : Icons.download_rounded,
                              size: 20,
                            ),
                      label: Text(
                        _downloading
                            ? 'Downloading…'
                            : _installing
                            ? 'Installing…'
                            : ready
                            ? 'Install update'
                            : 'Download & install',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                TextButton(
                  onPressed: busy
                      ? null
                      : () {
                          Haptics.tap();
                          AppUpdateService.openReleasePage(
                            widget.update.pageUrl,
                          );
                        },
                  style: TextButton.styleFrom(
                    foregroundColor: palette.amber,
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  child: const Text('GitHub'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
