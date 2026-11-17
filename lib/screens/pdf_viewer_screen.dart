import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../providers/pdf_viewer_provider.dart';
import '../services/display_cutout.dart';
import '../services/haptics.dart';
import '../services/pdf_search_service.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import '../widgets/pressable_scale.dart';

/// A continuous PDF reader with a smooth, frame-driven auto scroller.
///
/// The scroller advances the scroll offset by a tiny amount on every frame
/// using the real elapsed time, so the motion is perfectly even instead of
/// being a chain of start/stop animations. At the default speed (1.0x) one
/// full page takes exactly 60 seconds.
class PdfViewerScreen extends StatefulWidget {
  const PdfViewerScreen({super.key, this.initialPath});

  /// Optional PDF to open when this screen appears (used by the home screen).
  final String? initialPath;

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen>
    with SingleTickerProviderStateMixin {
  static const double _horizontalPadding = 16;
  // The page column starts below the floating header: a 92dp band of breathing
  // room above page one.
  static const double _topPadding = 92;
  static const double _pageGap = 16;

  late final PdfViewerProvider _provider;
  late final ScrollController _scrollController;
  final ScrollController _hScrollController = ScrollController();
  late final Ticker _ticker;

  final ValueNotifier<int> _currentPage = ValueNotifier<int>(1);
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  static const double _minZoom = 1.0;
  static const double _maxZoom = 5.0;

  double _zoom = 1.0;

  // Live pinch: the layout is rebuilt at the new scale on every move, so
  // zooming out reveals more of the document instead of shrinking the
  // viewport into a blank frame, and there is no snap when fingers lift.
  final ValueNotifier<double> _zoomNotifier = ValueNotifier<double>(1.0);
  bool _pinchActive = false;
  double _contentExtent = 0;
  double _layoutExtentWidth = 0;
  Size _viewportSize = Size.zero;
  double _baseWidth = 0;
  final Map<int, Offset> _activePointers = <int, Offset>{};

  Duration? _lastTick;
  int _seenRevision = 0;
  bool _controlsVisible = true;
  int _restoreRevision = -1;
  Timer? _scrollSaveTimer;

  // Immersive reading: scrolling hides the status bar, then it returns once
  // the page settles (and only while the controls are on screen).
  bool _statusBarHidden = false;
  Timer? _statusBarRevealTimer;

  // The island: a pure-black capsule parked on the camera cutout. It stays
  // collapsed until tapped, then the header drops down beneath it.
  static const String _islandOffsetKey = 'reader_island_offset';
  static const double _islandWidth = 188;
  static const double _islandHeight = 46;
  static const double _islandExpandedHeight = 112;
  bool _islandExpanded = false;
  double _islandOffset = 0; // horizontal nudge, as a fraction of screen width
  DisplayCutout? _cutout;
  Size? _lastScreenSize;

  // Find (Google Drive-style find-in-page overlay).
  bool _findOpen = false;
  String _findQuery = '';
  int _findIndex = -1; // 0-based index into the logical matches
  int _findTotal = 0; // number of logical occurrences (not rects)
  List<PdfFindMatch> _findMatches = const [];
  bool _findSearching = false;
  Timer? _findDebounce;
  int _findRevision = 0;
  final TextEditingController _findController = TextEditingController();
  final FocusNode _findFocus = FocusNode();

  // Page layout (recomputed only when the document or width changes).
  double? _layoutWidth;
  int _layoutRevision = -1;
  List<double> _pageHeights = const <double>[];
  List<double> _pageTops = const <double>[];

  @override
  void initState() {
    super.initState();
    _provider = context.read<PdfViewerProvider>();
    _seenRevision = _provider.documentRevision;
    _scrollController = ScrollController()..addListener(_handleScroll);
    _ticker = createTicker(_onTick);
    _provider.addListener(_handleProviderChanged);
    // The reader starts with its chrome visible; make sure a previous
    // immersive session did not leave the status bar hidden.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    unawaited(_loadIslandState());

    final initialPath = widget.initialPath;
    if (initialPath != null &&
        (!_provider.hasDocument || _provider.filePath != initialPath)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _provider.openFile(initialPath);
      });
    } else if (_provider.hasDocument) {
      // Reader opened with a document that is already loaded: the
      // documentRevision hasn't changed so we can't rely on the revision
      // path — apply the saved position directly.
      WidgetsBinding.instance.addPostFrameCallback(_tryRestoreScrollPosition);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Rotating moves the cutout (usually to the side), so the camera rect is
    // re-read whenever the screen shape changes.
    final size = MediaQuery.sizeOf(context);
    if (_lastScreenSize != null && _lastScreenSize != size) {
      unawaited(_refreshCutout());
    }
    _lastScreenSize = size;
  }

  @override
  void dispose() {
    unawaited(WakelockPlus.disable().catchError((_) {}));
    _scrollSaveTimer?.cancel();
    _statusBarRevealTimer?.cancel();
    // Leave the reader in the same system-bar state the rest of the app uses.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    final path = _provider.filePath;
    if (path != null && _scrollController.hasClients) {
      final position = _scrollController.position;
      if (position.maxScrollExtent > 0) {
        unawaited(
          _provider.rememberScrollFraction(
            path,
            (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0),
          ),
        );
      }
    }
    unawaited(PdfSearchService.instance.clearFindCache());
    _findDebounce?.cancel();
    _findController.dispose();
    _findFocus.dispose();
    _provider.removeListener(_handleProviderChanged);
    _ticker.dispose();
    _scrollController.dispose();
    _hScrollController.dispose();
    _currentPage.dispose();
    _progress.dispose();
    _zoomNotifier.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Auto scroll engine
  // ---------------------------------------------------------------------------

  /// Jumps to the remembered scroll position for the current document, if
  /// one was stored. Retries across frames until the layout/positions are
  /// ready (the page heights are laid out only after the first paint).
  void _tryRestoreScrollPosition([Duration? _]) {
    final revision = _restoreRevision; // don't apply to a newer revision
    final path = _provider.filePath;
    if (path == null) return;
    if (revision != -1 && revision != _seenRevision) return; // stale restore
    if (!_scrollController.hasClients || _pageHeights.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback(_tryRestoreScrollPosition);
      return;
    }

    final position = _scrollController.position;
    final max = position.maxScrollExtent;
    if (max <= 0) {
      _restoreRevision = -1;
      return;
    }

    _provider.recentScrollFraction(path).then((fraction) {
      if (!mounted || !_scrollController.hasClients || _pageHeights.isEmpty) {
        return;
      }
      final latest = _scrollController.position;
      if (fraction == null) {
        latest.jumpTo(0);
        _restoreRevision = -1;
        return;
      }
      final target = (fraction * max).clamp(0.0, max);
      latest.jumpTo(target);
      _restoreRevision = -1;
      _currentPage.value = _pageAt(target + latest.viewportDimension / 2) + 1;
      _progress.value = max <= 0 ? 0 : (target / max).clamp(0.0, 1.0);
    });
  }

  void _handleProviderChanged() {
    if (_provider.documentRevision != _seenRevision) {
      _seenRevision = _provider.documentRevision;
      _lastTick = null;
      _currentPage.value = 1;
      _progress.value = 0;
      _restoreRevision = _seenRevision;
      _findDebounce?.cancel();
      _findQuery = '';
      _findIndex = -1;
      _findTotal = 0;
      _findMatches = const [];
      _findController.clear();
      _findSearching = false;
      WidgetsBinding.instance.addPostFrameCallback(_tryRestoreScrollPosition);
    }

    final shouldRun =
        _provider.isRunning && _provider.hasDocument && !_provider.isLoading;
    if (shouldRun) {
      // Keep the screen awake during hands-free reading.
      unawaited(WakelockPlus.enable().catchError((_) {}));
    } else {
      unawaited(WakelockPlus.disable().catchError((_) {}));
    }
    if (shouldRun && !_ticker.isActive) {
      // If a previous run finished at the end, start over from the top.
      if (_scrollController.hasClients) {
        final position = _scrollController.position;
        if (position.pixels >= position.maxScrollExtent - 0.5) {
          _scrollController.jumpTo(0);
        }
      }
      _ticker.muted = false;
      _lastTick = null;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _lastTick = null;
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    // Skip the very first tick: it only establishes the time reference.
    final previous = _lastTick;
    _lastTick = elapsed;
    if (previous == null || _ticker.muted) return;

    if (!_scrollController.hasClients || _pageHeights.isEmpty) return;

    var dt = (elapsed - previous).inMicroseconds / 1000000.0;
    if (dt <= 0) return;
    // Guard against a huge jump after the app was paused/resumed.
    if (dt > 0.1) dt = 0.1;

    final position = _scrollController.position;
    final pageIndex = _pageAt(position.pixels + position.viewportDimension / 2);
    final pageHeight = _pageHeights[pageIndex];
    final pixelsPerSecond = pageHeight / _provider.secondsPerPage;
    final next = position.pixels + pixelsPerSecond * dt;

    if (next >= position.maxScrollExtent) {
      _scrollController.jumpTo(position.maxScrollExtent);
      _provider.stop();
      return;
    }
    _scrollController.jumpTo(next);
  }

  int _pageAt(double offset) {
    if (_pageTops.isEmpty) return 0;
    var low = 0;
    var high = _pageTops.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (_pageTops[mid] <= offset) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  void _handleScroll() {
    if (!_scrollController.hasClients || _pageHeights.isEmpty) return;
    final position = _scrollController.position;
    final index = _pageAt(position.pixels + position.viewportDimension / 2);
    final page = (index + 1).clamp(1, _provider.pageCount);
    if (_currentPage.value != page) _currentPage.value = page;

    final max = position.maxScrollExtent;
    _progress.value = max <= 0 ? 0 : (position.pixels / max).clamp(0.0, 1.0);

    // Persist the position so reopening this document lands here again.
    _schedulePositionSave();
  }

  void _schedulePositionSave() {
    _scrollSaveTimer?.cancel();
    _scrollSaveTimer = Timer(const Duration(milliseconds: 350), () {
      final path = _provider.filePath;
      if (path == null || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (position.maxScrollExtent <= 0) return;
      unawaited(
        _provider.rememberScrollFraction(
          path,
          (position.pixels / position.maxScrollExtent).clamp(0.0, 1.0),
        ),
      );
    });
  }

  void _restart() {
    if (!_scrollController.hasClients) return;
    _scrollController.jumpTo(0);
    _currentPage.value = 1;
    _progress.value = 0;
    final path = _provider.filePath;
    if (path != null) {
      unawaited(_provider.clearScrollFraction(path));
    }
  }

  void _setScrubbing(bool scrubbing) {
    _ticker.muted = scrubbing;
    if (!scrubbing) _lastTick = null;
  }

  void _openFind() {
    final path = _provider.filePath;
    if (path == null) return;
    _provider.stop();
    _statusBarRevealTimer?.cancel();
    _setStatusBarHidden(false);
    setState(() => _findOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  void _closeFind() {
    _findDebounce?.cancel();
    _findFocus.unfocus();
    FocusScope.of(context).unfocus();
    setState(() {
      _findOpen = false;
      _findQuery = '';
      _findIndex = -1;
      _findTotal = 0;
      _findMatches = const [];
      _findController.clear();
    });
    unawaited(PdfSearchService.instance.clearFindCache());
  }

  void _updateFindQuery(String query) {
    _findDebounce?.cancel();
    final revision = ++_findRevision;

    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _findQuery = '';
        _findIndex = -1;
        _findTotal = 0;
        _findMatches = const [];
        _findSearching = false;
      });
      return;
    }

    setState(() => _findSearching = true);
    _findDebounce = Timer(
      const Duration(milliseconds: 300),
      () => _runFind(trimmed, revision),
    );
  }

  /// Runs the search immediately (used by the keyboard's search key).
  void _submitFind(String value) {
    _findDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    final revision = ++_findRevision;
    setState(() => _findSearching = true);
    _runFind(trimmed, revision);
  }

  Future<void> _runFind(String query, int revision) async {
    try {
      final matches = await PdfSearchService.instance.findMatches(
        path: _provider.filePath ?? '',
        query: query,
      );
      if (!mounted || revision != _findRevision) return;
      // Rects are emitted per visual line, so the number of occurrences is
      // the last match id + 1 (ids are assigned in reading order).
      final total = matches.isEmpty ? 0 : matches.last.match + 1;
      _findQuery = query;
      setState(() {
        _findMatches = matches;
        _findTotal = total;
        _findIndex = total == 0 ? -1 : 0;
        _findSearching = false;
      });
      if (_findIndex >= 0) _scrollToFindMatch(_findIndex);
    } catch (_) {
      if (!mounted || revision != _findRevision) return;
      setState(() {
        _findMatches = const [];
        _findTotal = 0;
        _findIndex = -1;
        _findSearching = false;
      });
    }
  }

  /// Scrolls to the given occurrence. Used by the up/down match navigator.
  ///
  /// Works across page boundaries, keeps the current zoom untouched, and
  /// brings the match into view on both axes (at 2x+ the target can be far
  /// off-screen horizontally even when the page is right).
  void _scrollToFindMatch(int index) {
    if (_findMatches.isEmpty || _pageHeights.isEmpty) return;
    if (index < 0 || index >= _findTotal) return;
    PdfFindMatch? match;
    for (final candidate in _findMatches) {
      if (candidate.match == index) {
        match = candidate;
        break;
      }
    }
    if (match == null) return;

    final pageIndex = match.page - 1;
    if (pageIndex < 0 || pageIndex >= _pageTops.length) return;

    final pageTop = _pageTops[pageIndex];
    final pageHeight = _pageHeights[pageIndex];
    final viewport = _scrollController.hasClients
        ? _scrollController.position.viewportDimension
        : _viewportSize.height;
    final centerY = pageTop + (match.y + match.h / 2) * pageHeight;
    final maxY = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : (_contentExtent - viewport).clamp(0.0, double.infinity);
    final targetY = (centerY - viewport / 2).clamp(0.0, maxY);

    // Horizontal: keep the zoomed page where it is unless the match is
    // actually outside the current window, then centre it.
    final pageWidth = _baseWidth * _zoom;
    final viewportWidth = _viewportSize.width;
    final maxX = (_layoutExtentWidth - viewportWidth).clamp(
      0.0,
      double.infinity,
    );
    if (maxX > 0 && _hScrollController.hasClients) {
      final position = _hScrollController.position;
      final centerX = _horizontalPadding + (match.x + match.w / 2) * pageWidth;
      final visibleLeft = position.pixels;
      final left = centerX - match.w * pageWidth / 2;
      final right = centerX + match.w * pageWidth / 2;
      if (left < visibleLeft || right > visibleLeft + viewportWidth) {
        final targetX = (centerX - viewportWidth / 2).clamp(0.0, maxX);
        position.applyContentDimensions(0.0, maxX);
        position.jumpTo(targetX);
      }
    }

    if (_scrollController.hasClients) {
      final position = _scrollController.position;
      position.applyContentDimensions(0.0, maxY);
      position.jumpTo(targetY);
    }
    _currentPage.value = pageIndex + 1;
  }

  void _stepFindMatch(int delta) {
    if (_findTotal == 0) return;
    Haptics.selection();
    final next = _findIndex < 0
        ? (delta > 0 ? 0 : _findTotal - 1)
        : (_findIndex + delta) % _findTotal;
    setState(() => _findIndex = next);
    _scrollToFindMatch(next);
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    // Immersive: any scroll (drag or auto) retires the status bar. Position
    // restores and programmatic jumps are not "scrolling" for this purpose.
    final userDrag =
        (notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is ScrollUpdateNotification &&
            notification.dragDetails != null);
    if (userDrag || _provider.isRunning) _onScrollActivity();
    // Pause the engine while the reader drags the page, then pick up again
    // from exactly where they left it.
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _ticker.muted = true;
    } else if (notification is ScrollEndNotification) {
      _ticker.muted = false;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _lastTick = null;
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // Layout helpers
  // ---------------------------------------------------------------------------

  void _ensureLayout(double contentWidth) {
    if (_layoutWidth == contentWidth &&
        _layoutRevision == _provider.documentRevision) {
      return;
    }
    // Gaps scale with zoom so every page's geometry is a pure scale of the
    // unzoomed layout; that keeps pinch anchoring exact.
    final gap = _pageGap * _zoom;
    final aspects = _provider.aspectRatios;
    if (_pageHeights.length != aspects.length) {
      _pageHeights = List<double>.filled(aspects.length, 0);
      _pageTops = List<double>.filled(aspects.length, 0);
    }
    var y = _topPadding;
    for (var index = 0; index < aspects.length; index++) {
      final aspect = aspects[index].clamp(0.2, 5.0).toDouble();
      final height = contentWidth / aspect;
      _pageHeights[index] = height;
      _pageTops[index] = y;
      y += height + gap;
    }
    _layoutWidth = contentWidth;
    _layoutRevision = _provider.documentRevision;
    _layoutExtentWidth = contentWidth + _horizontalPadding * 2;
    // Every row carries its own bottom gap (itemExtentBuilder), then the list
    // adds 150px of trailing room, so the extent is y + 150. Keeping this in
    // sync with the list is what makes exact search jumps possible.
    _contentExtent = aspects.isEmpty ? 0 : y + 150;
  }

  // ---------------------------------------------------------------------------
  // File picking
  // ---------------------------------------------------------------------------

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const <String>['pdf'],
      );
      final path = result?.path;
      if (path == null) return;
      _provider.stop();
      await _provider.openFile(path);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open the file picker: $error')),
      );
    }
  }

  void _toggleControls() {
    if (!_provider.hasDocument) return;
    setState(() {
      // A tap on the page never opens the header: that is the island's job.
      // It only puts the header away, and toggles the bottom controls.
      _islandExpanded = false;
      _controlsVisible = !_controlsVisible;
    });
    _statusBarRevealTimer?.cancel();
    // Chrome on screen means the status bar is useful; hiding the controls is
    // also the signal for full immersive reading.
    _setStatusBarHidden(!_controlsVisible);
  }

  // ---------------------------------------------------------------------------
  // Island
  // ---------------------------------------------------------------------------

  Future<void> _loadIslandState() async {
    final cutout = await DisplayCutoutService.query();
    final prefs = await SharedPreferences.getInstance();
    final stored = (prefs.getDouble(_islandOffsetKey) ?? 0).clamp(-0.6, 0.6);
    if (!mounted) return;
    setState(() {
      _cutout = cutout;
      _islandOffset = stored.toDouble();
    });
  }

  Future<void> _refreshCutout() async {
    final cutout = await DisplayCutoutService.query();
    if (!mounted) return;
    setState(() => _cutout = cutout);
  }

  void _toggleIsland() {
    if (!_provider.hasDocument) return;
    Haptics.tap();
    setState(() => _islandExpanded = !_islandExpanded);
    _statusBarRevealTimer?.cancel();
    _setStatusBarHidden(!(_islandExpanded || _controlsVisible));
  }

  /// Centres the island on the camera, then applies the reader's nudge,
  /// clamped so the capsule can never leave the screen.
  double _islandCenterX(DisplayCutout? cutout, double width) {
    final defaultCenter = cutout != null ? cutout.centerX : width / 2;
    final minCenter = _islandWidth / 2 + 8;
    final maxCenter = width - _islandWidth / 2 - 8;
    if (maxCenter <= minCenter) return width / 2;
    return (defaultCenter + _islandOffset * width).clamp(minCenter, maxCenter);
  }

  void _dragIsland(DragUpdateDetails details) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) return;
    setState(() {
      _islandOffset = (_islandOffset + details.delta.dx / width).clamp(
        -0.6,
        0.6,
      );
    });
  }

  void _resetIslandAlignment() {
    Haptics.selection();
    setState(() => _islandOffset = 0);
    unawaited(_saveIslandOffset());
  }

  Future<void> _saveIslandOffset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_islandOffsetKey, _islandOffset);
  }

  /// Hides or shows only the status bar; the navigation bar stays put.
  void _setStatusBarHidden(bool hidden) {
    if (_statusBarHidden == hidden) return;
    _statusBarHidden = hidden;
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: hidden
          ? const <SystemUiOverlay>[SystemUiOverlay.bottom]
          : SystemUiOverlay.values,
    );
  }

  /// Any scroll gesture dims the status bar. It comes back once the page has
  /// settled, and only if the reader chrome is visible.
  void _onScrollActivity() {
    _setStatusBarHidden(true);
    _statusBarRevealTimer?.cancel();
    _statusBarRevealTimer = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      if (_controlsVisible || _islandExpanded || _findOpen) {
        _setStatusBarHidden(false);
      }
    });
  }

  // Google Drive-style pinch: the document is re-laid out at the new scale on
  // every move around the moving midpoint, so zoom-in and zoom-out are exact
  // and momentum-free. Offsets are corrected analytically before the frame is
  // built, which keeps the content point under your fingers fixed.
  void _handlePointerDown(PointerDownEvent event) {
    _activePointers[event.pointer] = event.localPosition;
    if (_activePointers.length == 2) {
      if (!_pinchActive) {
        _ticker.muted = true;
        setState(() => _pinchActive = true);
        // End any ongoing fling; the list is frozen for the duration.
        if (_scrollController.hasClients &&
            _scrollController.position.isScrollingNotifier.value) {
          _scrollController.jumpTo(_scrollController.offset);
        }
      }
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_activePointers.containsKey(event.pointer)) return;
    if (!_pinchActive || _activePointers.length != 2) {
      _activePointers[event.pointer] = event.localPosition;
      return;
    }

    final previous = _activePointers.values.toList();
    final prevFocal = (previous[0] + previous[1]) / 2;
    final prevDistance = (previous[0] - previous[1]).distance;

    _activePointers[event.pointer] = event.localPosition;
    final pointers = _activePointers.values.toList();
    final focal = (pointers[0] + pointers[1]) / 2;
    final distance = (pointers[0] - pointers[1]).distance;

    final z0 = _zoom;
    final ratio = prevDistance <= 0.0 ? 1.0 : distance / prevDistance;
    final z1 = (z0 * ratio).clamp(_minZoom, _maxZoom);
    if ((z1 - z0).abs() < 0.00005) return;
    final k = z1 / z0;

    // Keep the content point that was under the old midpoint under the new
    // one. Layout-scale mapping is linear: screen = pad - offset + p * zoom.
    final ox0 = _hScrollController.hasClients
        ? _hScrollController.position.pixels
        : 0.0;
    final oy0 = _scrollController.hasClients
        ? _scrollController.position.pixels
        : 0.0;
    final targetX =
        k * ox0 + (1 - k) * _horizontalPadding + k * prevFocal.dx - focal.dx;
    final targetY =
        k * oy0 + (1 - k) * _topPadding + k * prevFocal.dy - focal.dy;

    _zoom = z1;
    // Recompute page geometry now so the offsets below are valid for the
    // layout that is about to be built (no post-frame lag, no snap).
    _ensureLayout(_baseWidth * z1);
    _zoomNotifier.value = z1;

    final maxX = (_layoutExtentWidth - _viewportSize.width).clamp(
      0.0,
      double.infinity,
    );
    final maxY = (_contentExtent - _viewportSize.height).clamp(
      0.0,
      double.infinity,
    );
    _jumpScroll(_hScrollController, targetX, maxX);
    _jumpScroll(_scrollController, targetY, maxY);
  }

  /// Jumps [controller] to [target] after teaching the position the new content
  /// dimensions. Without this the stale max extent starts a ballistic settle
  /// that fights the next zoom frame (the classic pinch jitter).
  void _jumpScroll(ScrollController controller, double target, double max) {
    if (!controller.hasClients) return;
    final position = controller.position;
    position.applyContentDimensions(0.0, max);
    position.jumpTo(target.clamp(0.0, max));
  }

  void _handlePointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);

    if (_pinchActive && _activePointers.length < 2) {
      _zoom = _zoom.clamp(_minZoom, _maxZoom);
      _zoomNotifier.value = _zoom;
      _ticker.muted = false;
      _lastTick = null;
      setState(() => _pinchActive = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // The live inset, so the floating chrome rises into the space the status
    // bar frees up and drops back when it returns.
    final topInset = MediaQuery.paddingOf(context).top;
    final media = MediaQuery.of(context);
    final isLight = Theme.of(context).brightness == Brightness.light;

    // Island geometry. The raw (view) inset survives the status bar hiding, so
    // the island keeps covering the camera instead of jumping up with it.
    final screenWidth = media.size.width;
    final viewTop = media.viewPadding.top;
    final cutout = _cutout;
    final islandCenterY = cutout != null
        ? cutout.centerY
        : (viewTop > 0 ? viewTop * 0.5 : 22.0);
    final islandTop = (islandCenterY - _islandHeight / 2).clamp(0.0, 60.0);
    final islandCenterX = _islandCenterX(cutout, screenWidth);
    // Expanded, the island becomes the whole reader control surface and
    // widens to the screen; collapsed, it sits on the camera.
    final islandExpandedWidth = (screenWidth - 24).clamp(_islandWidth, 560.0);
    // Grow the panel a little for large system text so the title and page
    // line never have to be clipped.
    final textScale = media.textScaler.scale(1).clamp(1.0, 1.4);
    final currentIslandHeight = _islandExpanded
        ? _islandExpandedHeight * textScale
        : _islandHeight;
    final currentIslandLeft = _islandExpanded
        ? (screenWidth - islandExpandedWidth) / 2
        : islandCenterX - _islandWidth / 2;
    final islandBottom = islandTop + currentIslandHeight;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Transparent status bar: the document shows through the strip instead
      // of the app painting a bar color over it. Once the island expands the
      // strip is black, so the icons switch to light.
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: (_islandExpanded || !isLight)
            ? Brightness.light
            : Brightness.dark,
        statusBarBrightness: (_islandExpanded || !isLight)
            ? Brightness.dark
            : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: colorScheme.surface,
        // Full-bleed reader: the document runs all the way under the status bar.
        // The floating chrome insets itself instead of the whole screen.
        body: Stack(
          children: [
            // Soft vertical wash behind the document; keeps the paper feeling
            // lit instead of pasted on a flat fill.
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
                        colorScheme.surfaceDim,
                        0.6,
                      )!,
                    ],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: _handlePointerEnd,
                onPointerCancel: _handlePointerEnd,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _toggleControls,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _zoomNotifier,
                    builder: (context, zoom, _) {
                      return Selector<PdfViewerProvider, _DocumentState>(
                        selector: (_, provider) => _DocumentState(
                          isLoading: provider.isLoading,
                          hasDocument: provider.hasDocument,
                          errorMessage: provider.errorMessage,
                          revision: provider.documentRevision,
                        ),
                        builder: (context, state, _) =>
                            _buildBody(context, state),
                      );
                    },
                  ),
                ),
              ),
            ),

            // The island. Collapsed it is a pill on the camera; tapping it
            // morphs the same capsule into the full reader control surface,
            // so the controls live in it rather than in a separate header.
            if (!_findOpen)
              AnimatedPositioned(
                duration: Expressive.settleDuration,
                curve: Expressive.settle,
                top: islandTop,
                left: currentIslandLeft,
                width: _islandExpanded ? islandExpandedWidth : _islandWidth,
                height: currentIslandHeight,
                child: Selector<PdfViewerProvider, bool>(
                  selector: (_, provider) =>
                      provider.hasDocument && !provider.isLoading,
                  builder: (context, show, _) {
                    return IgnorePointer(
                      ignoring: !show,
                      child: AnimatedOpacity(
                        duration: show
                            ? Expressive.enterDuration
                            : Expressive.exitDuration,
                        curve: show ? Expressive.enter : Expressive.exit,
                        opacity: show ? 1 : 0,
                        child: _ReaderIsland(
                          currentPage: _currentPage,
                          pageCount: _provider.pageCount,
                          progress: _progress,
                          onTap: _toggleIsland,
                          onCollapse: () {
                            if (_islandExpanded) _toggleIsland();
                          },
                          onBack: () => Navigator.of(context).maybePop(),
                          onSearch: _openFind,
                          onResetAlignment: _resetIslandAlignment,
                          onDragUpdate: _islandExpanded ? null : _dragIsland,
                          onDragEnd: _islandExpanded
                              ? null
                              : (_) => unawaited(_saveIslandOffset()),
                        ),
                      ),
                    );
                  },
                ),
              ),
            // The find bar is only mounted while open: keeping a TextField in
            // the tree (even faded out) let autofocus pop the keyboard the
            // moment the reader opened.
            if (_findOpen)
              Align(
                alignment: Alignment.topCenter,
                child: AnimatedPadding(
                  duration: Expressive.settleDuration,
                  curve: Expressive.settle,
                  padding: EdgeInsets.only(top: topInset),
                  child: _Chrome(
                    visible: true,
                    fromTop: true,
                    child: _FindBar(
                      controller: _findController,
                      focusNode: _findFocus,
                      query: _findQuery,
                      searching: _findSearching,
                      total: _findTotal,
                      index: _findIndex,
                      onChanged: _updateFindQuery,
                      onSubmitted: _submitFind,
                      onPrevious: () => _stepFindMatch(-1),
                      onNext: () => _stepFindMatch(1),
                      onClose: _closeFind,
                    ),
                  ),
                ),
              ),

            // Bottom controls
            Align(
              alignment: Alignment.bottomCenter,
              child: Selector<PdfViewerProvider, bool>(
                selector: (_, provider) =>
                    provider.hasDocument && !provider.isLoading,
                builder: (context, showControls, _) {
                  return _Chrome(
                    visible: _controlsVisible && showControls,
                    fromTop: false,
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.only(bottom: 8),
                      child: _BottomControls(
                        currentPage: _currentPage,
                        onRestart: _restart,
                      ),
                    ),
                  );
                },
              ),
            ),

            // Side scrollbar: grab the thumb to scrub through the document.
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              top: islandBottom + (_islandExpanded ? 14 : 18),
              bottom: _controlsVisible ? 210 : 24,
              right: 0,
              child: Selector<PdfViewerProvider, bool>(
                selector: (_, provider) =>
                    provider.hasDocument && !provider.isLoading,
                builder: (context, show, _) {
                  return IgnorePointer(
                    ignoring: !show,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: show ? 1 : 0,
                      child: SizedBox(
                        width: 34,
                        child: _PageScrubber(
                          controller: _scrollController,
                          currentPage: _currentPage,
                          pageCount: _provider.pageCount,
                          onScrubbingChanged: _setScrubbing,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, _DocumentState state) {
    if (state.isLoading) {
      return Consumer<PdfViewerProvider>(
        builder: (context, provider, _) => _LoadingView(
          fileName: provider.fileName,
          progress: provider.preparationProgress,
          preparedPages: provider.preparedPages,
          totalPages: provider.totalPages,
        ),
      );
    }
    if (state.errorMessage != null) {
      return _MessageView(
        icon: Icons.error_outline_rounded,
        title: 'Something went wrong',
        message: state.errorMessage!,
        actionLabel: 'Open another PDF',
        onAction: _pickFile,
      );
    }
    if (!state.hasDocument) {
      return _MessageView(
        icon: Icons.picture_as_pdf_outlined,
        title: 'Open a PDF to start reading',
        message:
            'Autoscroll reads the document for you — one full page per minute '
            'at 1.0×, hands free.',
        actionLabel: 'Choose PDF',
        onAction: _pickFile,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportSize = constraints.biggest;
        final baseWidth = constraints.maxWidth - _horizontalPadding * 2;
        _baseWidth = baseWidth;
        final pageWidth = baseWidth * _zoom;
        _ensureLayout(pageWidth);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          controller: _hScrollController,
          // Freeze both axes while two fingers are pinching so the scrollables
          // cannot fight the zoom for control of the picture.
          physics: _pinchActive
              ? const NeverScrollableScrollPhysics()
              : const ClampingScrollPhysics(),
          child: SizedBox(
            width: pageWidth + _horizontalPadding * 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: _horizontalPadding,
              ),
              child: NotificationListener<ScrollNotification>(
                onNotification: _handleScrollNotification,
                child: ListView.builder(
                  controller: _scrollController,
                  // Freeze the document while two fingers are pinching.
                  physics: _pinchActive
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  padding: const EdgeInsets.only(top: _topPadding, bottom: 150),
                  // Every page height is known up front, so give the sliver the
                  // exact extent of each row. Without this, offsets for pages
                  // that are not built yet are estimates, and jumping to a
                  // search hit on a distant page lands on the wrong spot.
                  itemExtentBuilder: (index, _) =>
                      _pageHeights[index] + _pageGap * _zoom,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(1400),
                  itemCount: _pageHeights.length,
                  itemBuilder: (context, index) {
                    final page = index + 1;
                    final pageHighlights = <PdfFindMatch>[];
                    for (final match in _findMatches) {
                      if (match.page == page) pageHighlights.add(match);
                    }
                    final activeFindMatchId = _findTotal == 0 || _findIndex < 0
                        ? -1
                        : _findIndex;
                    // The row is a page plus the gap below it; keep the page
                    // pinned to the top of that slot.
                    return Align(
                      alignment: Alignment.topCenter,
                      child: RepaintBoundary(
                        child: _PdfPageView(
                          provider: _provider,
                          index: index,
                          width: pageWidth,
                          height: _pageHeights[index],
                          highlights: pageHighlights,
                          activeMatchId: activeFindMatchId,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Document state (used by the selector so speed changes don't rebuild pages)
// -----------------------------------------------------------------------------

class _DocumentState {
  const _DocumentState({
    required this.isLoading,
    required this.hasDocument,
    required this.errorMessage,
    required this.revision,
  });

  final bool isLoading;
  final bool hasDocument;
  final String? errorMessage;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is _DocumentState &&
      other.isLoading == isLoading &&
      other.hasDocument == hasDocument &&
      other.errorMessage == errorMessage &&
      other.revision == revision;

  @override
  int get hashCode =>
      Object.hash(isLoading, hasDocument, errorMessage, revision);
}

// -----------------------------------------------------------------------------
// Chrome fade/slide helper
// -----------------------------------------------------------------------------

class _Chrome extends StatelessWidget {
  const _Chrome({
    required this.visible,
    required this.fromTop,
    required this.child,
  });

  final bool visible;
  final bool fromTop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        duration: Expressive.enterDuration,
        curve: Expressive.enter,
        offset: visible ? Offset.zero : Offset(0, fromTop ? -1.05 : 1.05),
        child: AnimatedScale(
          duration: Expressive.enterDuration,
          curve: Expressive.settle,
          alignment: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
          scale: visible ? 1 : 0.96,
          child: AnimatedOpacity(
            duration: visible
                ? Expressive.enterDuration
                : Expressive.exitDuration,
            curve: visible ? Expressive.enter : Expressive.exit,
            opacity: visible ? 1 : 0,
            child: child,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Island
// -----------------------------------------------------------------------------

/// The reader control surface. Collapsed it is a pure-black pill on the camera
/// punch hole: page readout left, the lens untouched in the middle, play/pause
/// right. Tapping it morphs the same capsule into the full-width panel, so
/// back, the document title and search live *inside* the island instead of in a
/// separate header. The camera stays in the empty centre of the top row.
class _ReaderIsland extends StatelessWidget {
  const _ReaderIsland({
    required this.currentPage,
    required this.pageCount,
    required this.progress,
    required this.onTap,
    required this.onCollapse,
    required this.onBack,
    required this.onSearch,
    required this.onResetAlignment,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final ValueListenable<int> currentPage;
  final int pageCount;
  final ValueListenable<double> progress;
  final VoidCallback onTap;
  final VoidCallback onCollapse;
  final VoidCallback onBack;
  final VoidCallback onSearch;
  final VoidCallback onResetAlignment;
  final GestureDragUpdateCallback? onDragUpdate;
  final GestureDragEndCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        // Content only flips once the capsule has actually reached panel size:
        // mid-morph both layouts would be squeezed, and the pill is the right
        // thing to show while the shape is still small.
        final expanded = constraints.maxWidth > 280 && height > 110.5;
        final shape = BorderRadius.circular((height / 2).clamp(0.0, 34.0));

        return Semantics(
          button: true,
          label: 'Reader controls',
          hint: expanded
              ? 'Tap the empty space to collapse'
              : 'Tap for the controls, drag sideways to align, hold to reset',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: expanded ? onCollapse : onTap,
            onLongPress: expanded ? null : onResetAlignment,
            onHorizontalDragUpdate: expanded ? null : onDragUpdate,
            onHorizontalDragEnd: expanded ? null : onDragEnd,
            child: DecoratedBox(
              decoration: BoxDecoration(
                // Deliberately pure black, unlike the palette: the only way
                // the camera hole can vanish into the shape.
                color: const Color(0xFF000000),
                borderRadius: shape,
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: expanded ? 0.46 : 0.3,
                    ),
                    blurRadius: expanded ? 30 : 16,
                    offset: const Offset(0, 8),
                    spreadRadius: -4,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: shape,
                // No cross-fade here: the swap happens only when the capsule
                // has finished growing (or just started shrinking), so neither
                // layout is ever laid out at the other's size.
                child: expanded
                    ? _IslandExpanded(
                        currentPage: currentPage,
                        progress: progress,
                        onBack: onBack,
                        onSearch: onSearch,
                        onCollapse: onCollapse,
                      )
                    : _IslandCollapsed(
                        currentPage: currentPage,
                        pageCount: pageCount,
                        progress: progress,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The resting pill: page and progress on the left, the lens gap in the middle,
/// play/pause on the right.
class _IslandCollapsed extends StatelessWidget {
  const _IslandCollapsed({
    required this.currentPage,
    required this.pageCount,
    required this.progress,
  });

  final ValueListenable<int> currentPage;
  final int pageCount;
  final ValueListenable<double> progress;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          // Equal flex on both sides keeps the camera gap exactly in the
          // middle of the capsule.
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: ValueListenableBuilder<int>(
                    valueListenable: currentPage,
                    builder: (context, page, _) => Text(
                      '$page / $pageCount',
                      maxLines: 1,
                      style: textTheme.labelMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                _IslandProgress(progress: progress),
              ],
            ),
          ),
          // Nothing is drawn here: this is where the lens sits.
          const SizedBox(width: 34),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Selector<PdfViewerProvider, bool>(
                selector: (_, provider) => provider.isRunning,
                builder: (context, running, _) {
                  return _IslandPlayButton(
                    running: running,
                    size: 26,
                    onTap: () {
                      Haptics.toggle();
                      context.read<PdfViewerProvider>().toggle();
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The opened island: the reader chrome, drawn on the same black capsule.
class _IslandExpanded extends StatelessWidget {
  const _IslandExpanded({
    required this.currentPage,
    required this.progress,
    required this.onBack,
    required this.onSearch,
    required this.onCollapse,
  });

  final ValueListenable<int> currentPage;
  final ValueListenable<double> progress;
  final VoidCallback onBack;
  final VoidCallback onSearch;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final foreground = Colors.white.withValues(alpha: 0.96);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Column(
        children: [
          Row(
            children: [
              _CircleIconButton(
                icon: Icons.arrow_back_rounded,
                onPressed: onBack,
                tooltip: 'Back',
                background: Colors.white.withValues(alpha: 0.13),
                foreground: foreground,
                size: 38,
              ),
              // The camera sits here, between the two groups.
              const Spacer(),
              Selector<PdfViewerProvider, bool>(
                selector: (_, provider) =>
                    provider.hasDocument && !provider.isLoading,
                builder: (context, canSearch, _) {
                  return _CircleIconButton(
                    icon: Icons.search_rounded,
                    onPressed: canSearch ? onSearch : null,
                    tooltip: 'Search in PDF',
                    background: context
                        .watch<PaletteController>()
                        .palette
                        .amber,
                    foreground: const Color(0xFF000000),
                    size: 38,
                  );
                },
              ),
              const SizedBox(width: 8),
              _CircleIconButton(
                icon: Icons.keyboard_arrow_up_rounded,
                onPressed: onCollapse,
                tooltip: 'Hide controls',
                background: Colors.white.withValues(alpha: 0.13),
                foreground: foreground,
                size: 38,
              ),
            ],
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Selector<PdfViewerProvider, ({String name, int pages})>(
                  selector: (_, provider) =>
                      (name: provider.fileName, pages: provider.pageCount),
                  builder: (context, info, _) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: foreground,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        ValueListenableBuilder<int>(
                          valueListenable: currentPage,
                          builder: (context, page, _) => Text(
                            'Page $page of ${info.pages}',
                            maxLines: 1,
                            style: textTheme.labelSmall?.copyWith(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              Selector<PdfViewerProvider, bool>(
                selector: (_, provider) => provider.isRunning,
                builder: (context, running, _) {
                  return _IslandPlayButton(
                    running: running,
                    size: 34,
                    onTap: () {
                      Haptics.toggle();
                      context.read<PdfViewerProvider>().toggle();
                    },
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 9),
          _IslandProgress(progress: progress),
        ],
      ),
    );
  }
}

class _IslandProgress extends StatelessWidget {
  const _IslandProgress({required this.progress});

  final ValueListenable<double> progress;

  @override
  Widget build(BuildContext context) {
    final accent = context.watch<PaletteController>().palette.amber;

    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 3,
        child: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (context, value, _) => LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            backgroundColor: Colors.white.withValues(alpha: 0.16),
            valueColor: AlwaysStoppedAnimation<Color>(accent),
          ),
        ),
      ),
    );
  }
}

class _IslandPlayButton extends StatelessWidget {
  const _IslandPlayButton({
    required this.running,
    required this.onTap,
    this.size = 26,
  });

  final bool running;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = context.watch<PaletteController>().palette.amber;

    return PressableScale(
      enabled: true,
      onTap: onTap,
      pressedScale: 0.88,
      semanticLabel: running ? 'Pause auto-scroll' : 'Start auto-scroll',
      child: SizedBox(
        width: size + 6,
        height: size + 6,
        child: AnimatedSwitcher(
          duration: Expressive.settleDuration,
          switchInCurve: Expressive.enter,
          switchOutCurve: Expressive.exit,
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: animation,
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: Icon(
            running ? Icons.pause_rounded : Icons.play_arrow_rounded,
            key: ValueKey<bool>(running),
            size: size,
            color: accent,
          ),
        ),
      ),
    );
  }
}

/// A flat circular action used in the reader chrome.
class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.background,
    this.foreground,
    this.size = 44,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? background;
  final Color? foreground;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final fill = enabled
        ? (background ?? colorScheme.surfaceContainerHighest)
        : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55);
    final tint = enabled
        ? (foreground ?? colorScheme.onSurface)
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.5);
    final button = Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: SizedBox(
        width: size,
        height: size,
        child: Material(
          color: fill,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(icon, size: size * 0.5, color: tint),
          ),
        ),
      ),
    );
    if (tooltip == null || !enabled) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

// -----------------------------------------------------------------------------
// Bottom controls
// -----------------------------------------------------------------------------

class _BottomControls extends StatelessWidget {
  const _BottomControls({required this.currentPage, required this.onRestart});

  final ValueNotifier<int> currentPage;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shape = Expressive.shape(Expressive.radiusXLarge);
    // A navy panel warmed slightly toward the paper color at the far corner:
    // just enough gradient to feel lit, never a glossy effect.
    final panelGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [palette.navy, Color.lerp(palette.navy, palette.tan, 0.10)!],
    );

    return Consumer<PdfViewerProvider>(
      builder: (context, provider, _) {
        final enabled = provider.hasDocument && !provider.isLoading;
        final state = !enabled
            ? 'No document'
            : provider.isRunning
            ? 'Reading'
            : 'Paused';

        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            decoration: ShapeDecoration(
              shape: shape,
              gradient: panelGradient,
              shadows: Expressive.floatingShadow(
                palette.navy,
                alpha: isDark ? 0.6 : 0.28,
                blur: 40,
                y: 18,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 14, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _PlayButton(
                          running: provider.isRunning,
                          enabled: enabled,
                          onTap: () {
                            Haptics.toggle();
                            provider.toggle();
                          },
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                state,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleLarge?.copyWith(
                                  color: palette.tan,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.6,
                                  fontSize: 22,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                provider.paceLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelMedium?.copyWith(
                                  color: palette.tanMuted,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<int>(
                          valueListenable: currentPage,
                          builder: (context, page, _) {
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: ShapeDecoration(
                                color: palette.tan,
                                shape: Expressive.shape(14),
                              ),
                              child: Text(
                                enabled ? '$page/${provider.pageCount}' : '–/–',
                                style: textTheme.titleSmall?.copyWith(
                                  color: palette.navy,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 4),
                        _CircleIconButton(
                          icon: Icons.vertical_align_top_rounded,
                          onPressed: enabled ? onRestart : null,
                          tooltip: 'Back to first page',
                          background: palette.navyHigh,
                          foreground: palette.tan,
                          size: 40,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        year2023: false,
                        trackHeight: 12,
                        activeTrackColor: palette.amber,
                        inactiveTrackColor: palette.tan.withValues(alpha: 0.16),
                        thumbColor: palette.amber,
                        overlayShape: SliderComponentShape.noOverlay,
                      ),
                      child: Slider(
                        value: provider.speed,
                        min: PdfViewerProvider.minSpeed,
                        max: PdfViewerProvider.maxSpeed,
                        divisions: 75,
                        label: provider.speedLabel,
                        onChanged: enabled ? provider.setSpeed : null,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Slower',
                            style: textTheme.labelMedium?.copyWith(
                              color: palette.tanMuted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            provider.speedLabel,
                            style: textTheme.labelLarge?.copyWith(
                              color: palette.amber,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.2,
                            ),
                          ),
                          Text(
                            'Faster',
                            style: textTheme.labelMedium?.copyWith(
                              color: palette.tanMuted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The one primary control in the reader: a solid circle that never carries a
/// shadow. Its icon swaps with the state.
class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.running,
    required this.enabled,
    required this.onTap,
  });

  final bool running;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;

    return PressableScale(
      enabled: enabled,
      onTap: onTap,
      pressedScale: 0.9,
      semanticLabel: running ? 'Pause auto-scroll' : 'Start auto-scroll',
      child: Container(
        width: 66,
        height: 66,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(palette.amber, const Color(0xFFFFFFFF), 0.12)!,
              Color.lerp(palette.amber, palette.navy, 0.14)!,
            ],
          ),
          boxShadow: enabled
              ? Expressive.shadow(
                  palette.amber,
                  alpha: 0.42,
                  blur: 22,
                  y: 8,
                  spread: -4,
                )
              : null,
        ),
        child: Center(
          child: AnimatedSwitcher(
            duration: Expressive.settleDuration,
            switchInCurve: Expressive.enter,
            switchOutCurve: Expressive.exit,
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: Icon(
              running ? Icons.pause_rounded : Icons.play_arrow_rounded,
              key: ValueKey<bool>(running),
              size: 34,
              color: enabled ? palette.navy : palette.tanMuted,
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Side page scrubber
// -----------------------------------------------------------------------------

class _PageScrubber extends StatefulWidget {
  const _PageScrubber({
    required this.controller,
    required this.currentPage,
    required this.pageCount,
    required this.onScrubbingChanged,
  });

  final ScrollController controller;
  final ValueNotifier<int> currentPage;
  final int pageCount;
  final ValueChanged<bool> onScrubbingChanged;

  @override
  State<_PageScrubber> createState() => _PageScrubberState();
}

class _PageScrubberState extends State<_PageScrubber> {
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleScroll);
    widget.currentPage.addListener(_handlePage);
  }

  @override
  void didUpdateWidget(covariant _PageScrubber oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleScroll);
      widget.controller.addListener(_handleScroll);
    }
    if (oldWidget.currentPage != widget.currentPage) {
      oldWidget.currentPage.removeListener(_handlePage);
      widget.currentPage.addListener(_handlePage);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleScroll);
    widget.currentPage.removeListener(_handlePage);
    super.dispose();
  }

  void _handleScroll() {
    if (mounted) setState(() {});
  }

  /// One tick per page boundary while scrubbing: you feel where the pages are
  /// without watching the number.
  void _handlePage() {
    if (_dragging) Haptics.selection();
  }

  void _seek(double dy, double trackHeight, double thumbHeight) {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    final maxExtent = position.maxScrollExtent;
    if (maxExtent <= 0) return;

    final travel = (trackHeight - thumbHeight).clamp(0.0, double.infinity);
    if (travel <= 0) return;

    final ratio = ((dy - thumbHeight / 2) / travel).clamp(0.0, 1.0);
    position.jumpTo(ratio * maxExtent);
  }

  void _setDragging(bool value) {
    if (!mounted || _dragging == value) return;
    setState(() => _dragging = value);
    widget.onScrubbingChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackHeight = constraints.maxHeight;
        final position = widget.controller.hasClients
            ? widget.controller.position
            : null;
        final maxExtent = position?.maxScrollExtent ?? 0;
        final viewport = position?.viewportDimension ?? 0;
        final contentExtent = maxExtent + viewport;
        final visibleFraction = contentExtent <= 0
            ? 1.0
            : (viewport / contentExtent).clamp(0.0, 1.0);
        final thumbHeight = (trackHeight * visibleFraction).clamp(
          44.0,
          trackHeight,
        );
        final travel = (trackHeight - thumbHeight).clamp(0.0, double.infinity);
        final progress = maxExtent <= 0
            ? 0.0
            : ((position?.pixels ?? 0) / maxExtent).clamp(0.0, 1.0);
        final thumbTop = progress * travel;
        final thumbCenter = thumbTop + thumbHeight / 2;
        final badgeTop = (thumbCenter - 18).clamp(
          0.0,
          (trackHeight - 36).clamp(0.0, double.infinity),
        );

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            _seek(details.localPosition.dy, trackHeight, thumbHeight);
            _setDragging(true);
          },
          onTapUp: (_) => _setDragging(false),
          onTapCancel: () => _setDragging(false),
          onVerticalDragStart: (details) {
            _setDragging(true);
            _seek(details.localPosition.dy, trackHeight, thumbHeight);
          },
          onVerticalDragUpdate: (details) {
            _seek(details.localPosition.dy, trackHeight, thumbHeight);
          },
          onVerticalDragEnd: (_) => _setDragging(false),
          onVerticalDragCancel: () => _setDragging(false),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Track
              Positioned(
                right: 7,
                top: 0,
                bottom: 0,
                width: 6,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              // Filled portion
              Positioned(
                right: 7,
                top: 0,
                width: 6,
                height: thumbCenter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.34),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              // Thumb
              Positioned(
                right: 2,
                top: thumbTop,
                width: 16,
                height: thumbHeight,
                child: Container(
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: _dragging
                        ? Expressive.shadow(
                            colorScheme.primary,
                            alpha: 0.45,
                            blur: 16,
                            y: 4,
                            spread: -2,
                          )
                        : null,
                  ),
                  child: Center(
                    child: Container(
                      width: 3,
                      height: 18,
                      decoration: BoxDecoration(
                        color: colorScheme.onPrimary.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
              // Page badge while scrubbing
              if (_dragging)
                Positioned(
                  top: badgeTop,
                  right: 26,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: ShapeDecoration(
                      shape: Expressive.shape(12),
                      color: colorScheme.inverseSurface,
                      shadows: Expressive.shadow(
                        colorScheme.inverseSurface,
                        alpha: 0.3,
                        blur: 16,
                        y: 6,
                        spread: -4,
                      ),
                    ),
                    child: Text(
                      '${widget.currentPage.value} / ${widget.pageCount}',
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.onInverseSurface,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PdfPageView extends StatelessWidget {
  const _PdfPageView({
    required this.provider,
    required this.index,
    required this.width,
    required this.height,
    this.highlights = const <PdfFindMatch>[],
    this.activeMatchId = -1,
  });

  final PdfViewerProvider provider;
  final int index;
  final double width;
  final double height;
  final List<PdfFindMatch> highlights;
  final int activeMatchId;

  @override
  Widget build(BuildContext context) {
    final document = provider.document;
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Stack(
        children: [
          document == null
              ? const SizedBox.expand()
              : Image(
                  image: PdfPageImageProvider(
                    provider.pageImage(index),
                    index,
                    document.id,
                  ),
                  width: width,
                  height: height,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                  frameBuilder:
                      (context, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded || frame != null) {
                          return child;
                        }
                        return const ColoredBox(color: Colors.white);
                      },
                  errorBuilder: (context, error, stackTrace) {
                    return ColoredBox(
                      color: Colors.white,
                      child: Center(
                        child: Text(
                          'Page ${index + 1} could not be rendered',
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    );
                  },
                ),
          // Search highlights (drawn over the rasterized page). Every rect of
          // the active occurrence gets the strong style.
          for (final match in highlights)
            Positioned(
              left: match.x * width,
              top: match.y * height,
              width: match.w * width,
              height: match.h * height,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: match.match == activeMatchId
                        ? Colors.amber.withValues(alpha: 0.6)
                        : Colors.amber.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                    border: match.match == activeMatchId
                        ? Border.all(color: const Color(0xFF8A5A00), width: 1.5)
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Loading / empty / error views
// -----------------------------------------------------------------------------

class _LoadingView extends StatelessWidget {
  const _LoadingView({
    required this.fileName,
    required this.progress,
    required this.preparedPages,
    required this.totalPages,
  });

  final String fileName;
  final double progress;
  final int preparedPages;
  final int totalPages;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final palette = context.watch<PaletteController>().palette;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 104,
              height: 104,
              decoration: ShapeDecoration(
                shape: Expressive.shape(Expressive.radiusLarge),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(palette.amber, const Color(0xFFFFFFFF), 0.16)!,
                    Color.lerp(palette.amber, palette.navy, 0.12)!,
                  ],
                ),
                shadows: Expressive.shadow(
                  palette.amber,
                  alpha: 0.4,
                  blur: 28,
                  y: 12,
                  spread: -6,
                ),
              ),
              child: Center(
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(
                    strokeWidth: 3.5,
                    value: progress > 0 ? progress : null,
                    color: palette.navy,
                    backgroundColor: palette.navy.withValues(alpha: 0.15),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 26),
            Text(
              'Preparing your PDF…',
              textAlign: TextAlign.center,
              style: textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: -0.6,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: ShapeDecoration(
                color: colorScheme.surfaceContainerHigh,
                shape: Expressive.shape(12),
              ),
              child: Text(
                preparedPages > 0 && totalPages > 0
                    ? 'Page $preparedPages of $totalPages'
                    : fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final palette = context.watch<PaletteController>().palette;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 108,
              height: 108,
              decoration: ShapeDecoration(
                shape: Expressive.shape(Expressive.radiusLarge),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(palette.amber, const Color(0xFFFFFFFF), 0.16)!,
                    Color.lerp(palette.amber, palette.navy, 0.12)!,
                  ],
                ),
                shadows: Expressive.shadow(
                  palette.amber,
                  alpha: 0.36,
                  blur: 28,
                  y: 12,
                  spread: -6,
                ),
              ),
              child: Icon(icon, size: 46, color: palette.navy),
            ),
            const SizedBox(height: 28),
            Text(
              title,
              textAlign: TextAlign.center,
              style: textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: -0.7,
                height: 1.15,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              height: 60,
              child: FilledButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.folder_open_rounded),
                label: Text(actionLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FindBar extends StatelessWidget {
  const _FindBar({
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.searching,
    required this.total,
    required this.index,
    required this.onChanged,
    required this.onSubmitted,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final bool searching;
  final int total;
  final int index;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final hasQuery = query.isNotEmpty;
    final hasMatches = total > 0;
    final position = hasMatches ? index + 1 : 0;
    final shape = Expressive.shape(
      Expressive.radiusLarge,
      side: BorderSide(
        color: colorScheme.outlineVariant.withValues(alpha: 0.7),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        decoration: ShapeDecoration(
          shape: shape,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colorScheme.surfaceContainerLow,
              Color.lerp(
                colorScheme.surfaceContainerLow,
                colorScheme.surfaceContainerHigh,
                0.55,
              )!,
            ],
          ),
          shadows: Expressive.floatingShadow(
            palette.navy,
            alpha: isDark ? 0.55 : 0.16,
            blur: 28,
            y: 12,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              children: [
                Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.search,
                    style: textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    onChanged: onChanged,
                    onSubmitted: (value) {
                      onSubmitted(value);
                    },
                    decoration: InputDecoration(
                      hintText: 'Find in document',
                      hintStyle: textTheme.bodyLarge?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (searching)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: colorScheme.primary,
                    ),
                  )
                else if (hasQuery)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      hasMatches ? '$position/$total' : 'No matches',
                      style: textTheme.labelLarge?.copyWith(
                        color: hasMatches
                            ? colorScheme.onSurface
                            : colorScheme.error,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MiniIconButton(
                        icon: Icons.keyboard_arrow_up_rounded,
                        tooltip: 'Previous match',
                        onPressed: hasMatches ? onPrevious : null,
                      ),
                      _MiniIconButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        tooltip: 'Next match',
                        onPressed: hasMatches ? onNext : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                _CircleIconButton(
                  icon: Icons.close_rounded,
                  onPressed: onClose,
                  tooltip: 'Close find bar',
                  background: colorScheme.surfaceContainerHighest,
                  foreground: colorScheme.onSurface,
                  size: 40,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A 34dp icon button used inside compact grouped controls.
class _MiniIconButton extends StatelessWidget {
  const _MiniIconButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final color = enabled
        ? colorScheme.onSurface
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.4);

    final button = Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: SizedBox(
        width: 34,
        height: 34,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(icon, size: 20, color: color),
          ),
        ),
      ),
    );
    if (!enabled) return button;
    return Tooltip(message: tooltip, child: button);
  }
}
