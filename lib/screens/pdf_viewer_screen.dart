import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../providers/pdf_viewer_provider.dart';
import '../services/haptics.dart';
import '../services/pdf_search_service.dart';
import '../theme/expressive.dart';
import '../theme/palette.dart';
import '../widgets/fast_forward_button.dart';
import '../widgets/fast_forward_sheet.dart';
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

  // Rotation / window-size changes: page heights scale with the available
  // width, so keeping the raw pixel offset after a re-layout lands on a
  // different page. Remember the page and the point inside it at the top of
  // the viewport, then put that same point back under the top edge.
  double? _lastBaseWidth;
  ({int page, double fraction})? _layoutAnchor;
  double? _pendingAnchorOffset;
  bool _anchorJumpScheduled = false;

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
            page: _currentPage.value,
            pageCount: _provider.pageCount,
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
          page: _currentPage.value,
          pageCount: _provider.pageCount,
        ),
      );
    });
  }

  Future<void> _openFastForwardSettings() async {
    if (!_provider.hasDocument || _provider.isLoading) return;
    final selected = await showFastForwardSheet(
      context,
      selectedSpeed: _provider.fastForwardSpeed,
    );
    if (!mounted || selected == null) return;
    await _provider.setFastForwardSpeed(selected);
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

  /// Records which page (and how far into it) sits at the top of the viewport,
  /// before the layout is recomputed for a new screen width.
  /// `page` is -1 when pinned to the very top and -2 when pinned to the very
  /// bottom, so those positions survive a rotation as-is.
  void _captureLayoutAnchor() {
    if (!_scrollController.hasClients || _pageHeights.isEmpty) {
      _layoutAnchor = null;
      return;
    }
    final position = _scrollController.position;
    final pixels = position.pixels;
    final max = position.maxScrollExtent;
    if (max <= 0) {
      _layoutAnchor = null;
      return;
    }
    if (pixels <= 0.5) {
      _layoutAnchor = (page: -1, fraction: 0);
      return;
    }
    if (pixels >= max - 0.5) {
      _layoutAnchor = (page: -2, fraction: 0);
      return;
    }
    final page = _pageAt(pixels);
    final top = _pageTops[page];
    final fraction = ((pixels - top) / _pageHeights[page]).clamp(0.0, 1.0);
    _layoutAnchor = (page: page, fraction: fraction);
  }

  /// Puts the captured anchor back at the top of the viewport using the new
  /// page geometry. The jump happens after the frame so the list already has
  /// its new content dimensions.
  void _restoreLayoutAnchor() {
    final anchor = _layoutAnchor;
    _layoutAnchor = null;
    if (anchor == null || _pageHeights.isEmpty) return;

    double target;
    if (anchor.page == -1) {
      target = 0;
    } else if (anchor.page == -2 || anchor.page >= _pageTops.length) {
      target = double.infinity;
    } else {
      target =
          _pageTops[anchor.page] + anchor.fraction * _pageHeights[anchor.page];
    }
    _pendingAnchorOffset = target;
    if (_anchorJumpScheduled) return;
    _anchorJumpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _anchorJumpScheduled = false;
      final pending = _pendingAnchorOffset;
      _pendingAnchorOffset = null;
      if (!mounted || pending == null || !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      final max = position.maxScrollExtent;
      final target = pending == double.infinity ? max : pending.clamp(0.0, max);
      if ((position.pixels - target).abs() > 0.5) {
        // A layout change is not a real scroll: keep auto-scroll's clock and
        // the saved resume fraction from treating the correction as progress.
        _lastTick = null;
        position.jumpTo(target);
      }
    });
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
    Haptics.selection();
    setState(() => _controlsVisible = !_controlsVisible);
    _statusBarRevealTimer?.cancel();
    // Chrome on screen means the status bar is useful; hiding the controls is
    // also the signal for full immersive reading.
    _setStatusBarHidden(!_controlsVisible);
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
      if (_controlsVisible || _findOpen) _setStatusBarHidden(false);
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
    final isLight = Theme.of(context).brightness == Brightness.light;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Transparent status bar: the document shows through the strip instead
      // of the app painting a bar color over it.
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isLight ? Brightness.dark : Brightness.light,
        statusBarBrightness: isLight ? Brightness.light : Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: colorScheme.surface,
        // Full-bleed reader: the document runs all the way under the status bar.
        // The floating chrome insets itself instead of the whole screen.
        body: Stack(
          children: [
            Positioned.fill(child: ColoredBox(color: colorScheme.surface)),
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

            // Top bar / find bar (find replaces the top bar when open)
            Align(
              alignment: Alignment.topCenter,
              child: AnimatedPadding(
                duration: Expressive.settleDuration,
                curve: Expressive.settle,
                padding: EdgeInsets.only(top: topInset),
                child: _Chrome(
                  visible: _controlsVisible && !_findOpen,
                  fromTop: true,
                  child: _TopBar(
                    onBack: () => Navigator.of(context).maybePop(),
                    onSearch: _openFind,
                    progress: _progress,
                    currentPage: _currentPage,
                  ),
                ),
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
                        onFastForwardSettings: _openFastForwardSettings,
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
              top: (_controlsVisible ? 92 : 16) + topInset,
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
        // A change in available width (rotation, split screen, resizable
        // window) rescales every page, so preserve the document point at the
        // top of the viewport instead of the raw pixel offset.
        final widthChanged =
            _lastBaseWidth != null && (_lastBaseWidth! - baseWidth).abs() > 0.5;
        if (widthChanged) _captureLayoutAnchor();
        _lastBaseWidth = baseWidth;
        _baseWidth = baseWidth;
        final pageWidth = baseWidth * _zoom;
        _ensureLayout(pageWidth);
        if (widthChanged) _restoreLayoutAnchor();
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
// Top bar
// -----------------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.onBack,
    required this.onSearch,
    required this.progress,
    required this.currentPage,
  });

  final VoidCallback onBack;
  final VoidCallback onSearch;
  final ValueListenable<double> progress;
  final ValueListenable<int> currentPage;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    // Warm near-black floating card with a muted tan rim, matching the home
    // screen's Recent card and the classic reader mockup.
    final cardColor = Color.lerp(palette.navy, palette.tan, 0.055)!;
    final rimColor = Color.lerp(palette.navy, palette.tan, 0.46)!;
    final trackColor = Color.lerp(palette.navy, palette.tan, 0.22)!;
    final metaColor = Color.lerp(palette.tan, palette.navy, 0.22)!;
    final buttonBg = Color.lerp(palette.navy, palette.tan, 0.17)!;

    final shape = Expressive.shape(
      Expressive.radiusXLarge,
      side: BorderSide(color: rimColor, width: 1.5),
    );
    final clipShape = Expressive.shape(Expressive.radiusXLarge);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        decoration: ShapeDecoration(
          shape: shape,
          color: cardColor,
          shadows: Expressive.floatingShadow(
            palette.navy,
            alpha: 0.6,
            blur: 28,
            y: 12,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          shape: clipShape,
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _CircleIconButton(
                      icon: Icons.arrow_back_rounded,
                      onPressed: onBack,
                      tooltip: 'Back',
                      background: buttonBg,
                      foreground: palette.tan,
                      size: 48,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child:
                          Selector<
                            PdfViewerProvider,
                            ({String name, int pages})
                          >(
                            selector: (_, provider) => (
                              name: provider.fileName,
                              pages: provider.pageCount,
                            ),
                            builder: (context, info, _) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    info.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleLarge?.copyWith(
                                      color: palette.tan,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                      fontSize: 20,
                                      height: 1.15,
                                    ),
                                  ),
                                  if (info.pages > 0) ...[
                                    const SizedBox(height: 1),
                                    ValueListenableBuilder<int>(
                                      valueListenable: currentPage,
                                      builder: (context, page, _) {
                                        return Text(
                                          'Page $page of ${info.pages}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textTheme.labelMedium
                                              ?.copyWith(
                                                color: metaColor,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13,
                                                height: 1.15,
                                              ),
                                        );
                                      },
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                    ),
                    const SizedBox(width: 8),
                    Selector<PdfViewerProvider, bool>(
                      selector: (_, provider) =>
                          provider.hasDocument && !provider.isLoading,
                      builder: (context, canSearch, _) {
                        return _CircleIconButton(
                          icon: Icons.search_rounded,
                          onPressed: canSearch ? onSearch : null,
                          tooltip: 'Search in PDF',
                          background: palette.amber,
                          foreground: palette.navy,
                          size: 48,
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // Inset from the card rim so the track's rounded ends sit
                // comfortably inside the curved corners.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: ValueListenableBuilder<double>(
                    valueListenable: progress,
                    builder: (context, value, _) {
                      final clamped = value.clamp(0.0, 1.0);
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: Container(
                          height: 5,
                          alignment: Alignment.centerLeft,
                          color: trackColor,
                          child: FractionallySizedBox(
                            widthFactor: clamped,
                            heightFactor: 1,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.amber,
                                borderRadius: BorderRadius.circular(99),
                              ),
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
    final baseFill = background ?? colorScheme.surfaceContainerHighest;
    final baseTint = foreground ?? colorScheme.onSurface;
    final fill = enabled ? baseFill : baseFill.withValues(alpha: 0.5);
    final tint = enabled ? baseTint : baseTint.withValues(alpha: 0.5);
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
            onTap: onPressed == null
                ? null
                : () {
                    Haptics.tap();
                    onPressed!();
                  },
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
  const _BottomControls({required this.onFastForwardSettings});

  final VoidCallback onFastForwardSettings;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    final cardColor = Color.lerp(palette.navy, palette.tan, 0.055)!;
    final rimColor = Color.lerp(palette.navy, palette.tan, 0.46)!;
    final metaColor = Color.lerp(palette.tan, palette.navy, 0.22)!;

    final shape = Expressive.shape(
      Expressive.radiusXLarge,
      side: BorderSide(color: rimColor, width: 1.5),
    );
    final clipShape = Expressive.shape(Expressive.radiusXLarge);

    return Consumer<PdfViewerProvider>(
      builder: (context, provider, _) {
        final enabled = provider.hasDocument && !provider.isLoading;

        void nudgeSpeed(double delta) {
          if (!enabled) return;
          Haptics.selection();
          provider.nudgeSpeed(delta);
        }

        void startFastForwardHold() {
          if (!enabled) return;
          Haptics.tap();
          provider.setFastForwardHeld(true);
        }

        void endFastForwardHold() {
          provider.setFastForwardHeld(false);
        }

        void commitFastForwardTap() {
          if (!enabled) return;
          provider.toggleFastForward();
        }

        void openFastForwardSettings() {
          if (!enabled) return;
          // The first quick tap of a double-tap toggled fast-forward; undo it
          // so opening the speed picker leaves the current speed state alone.
          provider.toggleFastForward();
          onFastForwardSettings();
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(15, 0, 15, 12),
          child: Container(
            decoration: ShapeDecoration(
              shape: shape,
              color: cardColor,
              shadows: Expressive.floatingShadow(
                palette.navy,
                alpha: 0.6,
                blur: 40,
                y: 18,
              ),
            ),
            child: Material(
              color: Colors.transparent,
              shape: clipShape,
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 16, 11, 12),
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
                        const SizedBox(width: 6),
                        _DockButton(
                          semanticLabel: 'Decrease speed',
                          onTap: enabled ? () => nudgeSpeed(-0.25) : null,
                          child: _MinusGlyph(color: palette.tan),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  provider.speedLabel,
                                  maxLines: 1,
                                  style: textTheme.headlineMedium?.copyWith(
                                    color: palette.amber,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -0.8,
                                    fontSize: 28,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  provider.paceLabel,
                                  maxLines: 1,
                                  style: textTheme.labelMedium?.copyWith(
                                    color: metaColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        _DockButton(
                          semanticLabel: 'Increase speed',
                          onTap: enabled ? () => nudgeSpeed(0.25) : null,
                          child: _PlusGlyph(color: palette.tan),
                        ),
                        const SizedBox(width: 6),
                        FastForwardButton(
                          enabled: enabled,
                          active: provider.isFastForwarding,
                          speed: provider.fastForwardSpeed,
                          minSpeed: PdfViewerProvider.minFastForwardSpeed,
                          maxSpeed: PdfViewerProvider.maxFastForwardSpeed,
                          semanticLabel: provider.isFastForwardLatched
                              ? 'Turn off fast-forward at '
                                    '${provider.fastForwardSpeedLabel}. Hold '
                                    'and swipe up or down to change speed'
                              : 'Fast-forward at '
                                    '${provider.fastForwardSpeedLabel}. Hold '
                                    'and swipe up or down to change speed',
                          onPressStart: startFastForwardHold,
                          onHoldEnd: endFastForwardHold,
                          onTapCommitted: commitFastForwardTap,
                          onDoubleTap: openFastForwardSettings,
                          onSpeedChanged: (value) {
                            provider.updateFastForwardSpeed(value);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: _SpeedSlider(
                        value: provider.normalSpeed,
                        enabled: enabled,
                        onChanged: (value) {
                          final before = (provider.normalSpeed * 4).round();
                          provider.setSpeed(value);
                          if ((value * 4).round() != before) {
                            Haptics.selection();
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 2),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Slower',
                            style: textTheme.labelLarge?.copyWith(
                              color: metaColor,
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
                            ),
                          ),
                          Text(
                            'Faster',
                            style: textTheme.labelLarge?.copyWith(
                              color: metaColor,
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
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

/// The one primary control in the reader: a solid amber circle whose icon
/// swaps between play and pause.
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
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: enabled ? palette.amber : palette.amber.withValues(alpha: 0.5),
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
              size: running ? 38 : 42,
              color: palette.navy,
            ),
          ),
        ),
      ),
    );
  }
}

/// A 52dp dark circle used for the secondary reader controls (step down/up and
/// fast-forward). The glyph is laid out separately so the icon weight stays
/// steady. When [active] is true the circle fills with the accent color so an
/// engaged toggle is visible at a glance.
class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.semanticLabel,
    required this.onTap,
    required this.child,
  });

  final String semanticLabel;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final enabled = onTap != null;
    final buttonBg = Color.lerp(palette.navy, palette.tan, 0.17)!;

    return PressableScale(
      enabled: enabled,
      onTap: onTap,
      pressedScale: 0.9,
      semanticLabel: semanticLabel,
      child: Container(
        width: 52,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: enabled ? buttonBg : buttonBg.withValues(alpha: 0.55),
        ),
        child: Opacity(opacity: enabled ? 1 : 0.4, child: child),
      ),
    );
  }
}

class _MinusGlyph extends StatelessWidget {
  const _MinusGlyph({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 13,
      height: 3,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class _PlusGlyph extends StatelessWidget {
  const _PlusGlyph({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 13,
      height: 13,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 13,
            height: 3,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

/// Speed slider styled like the classic reader mockup: a rounded amber bar,
/// a tall thin amber thumb floating with a small gap, and a muted straight
/// track for the remainder.
class _SpeedSlider extends StatelessWidget {
  const _SpeedSlider({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;

  static const double _trackHeight = 14;
  static const double _thumbWidth = 4;
  static const double _thumbHeight = 35;
  static const double _gap = 6.5;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final trackColor = Color.lerp(palette.navy, palette.tan, 0.22)!;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final range = PdfViewerProvider.maxSpeed - PdfViewerProvider.minSpeed;
        final fraction = ((value - PdfViewerProvider.minSpeed) / range).clamp(
          0.0,
          1.0,
        );
        final travel = (width - _thumbWidth).clamp(0.0, double.infinity);
        final thumbCenter = _thumbWidth / 2 + fraction * travel;
        final activeRight = (thumbCenter - _thumbWidth / 2 - _gap).clamp(
          0.0,
          width,
        );
        final trackLeft = (thumbCenter + _thumbWidth / 2 + _gap).clamp(
          0.0,
          width,
        );

        void seek(double dx) {
          if (!enabled || travel <= 0) return;
          final f = ((dx - _thumbWidth / 2) / travel).clamp(0.0, 1.0);
          onChanged(PdfViewerProvider.minSpeed + f * range);
        }

        return Semantics(
          slider: true,
          enabled: enabled,
          label: 'Reading speed',
          value: '${value.toStringAsFixed(2)}x',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => seek(details.localPosition.dx),
            onHorizontalDragStart: (details) => seek(details.localPosition.dx),
            onHorizontalDragUpdate: (details) => seek(details.localPosition.dx),
            child: SizedBox(
              height: _thumbHeight,
              width: double.infinity,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (activeRight > 0)
                    Positioned(
                      left: 0,
                      top: (_thumbHeight - _trackHeight) / 2,
                      width: activeRight,
                      height: _trackHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: enabled
                              ? palette.amber
                              : palette.amber.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  if (trackLeft < width)
                    Positioned(
                      left: trackLeft,
                      top: (_thumbHeight - _trackHeight) / 2,
                      width: width - trackLeft,
                      height: _trackHeight,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: trackColor,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                  Positioned(
                    left: thumbCenter - _thumbWidth / 2,
                    top: 0,
                    width: _thumbWidth,
                    height: _thumbHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: enabled
                            ? palette.amber
                            : palette.amber.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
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
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;
    final cardColor = Color.lerp(palette.navy, palette.tan, 0.055)!;
    final rimColor = Color.lerp(palette.navy, palette.tan, 0.46)!;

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
          48.0,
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
              // Slim amber thumb, floating at the right edge of the page.
              Positioned(
                right: 6,
                top: thumbTop,
                width: 5,
                height: thumbHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.amber,
                    borderRadius: BorderRadius.circular(3),
                    boxShadow: _dragging
                        ? Expressive.shadow(
                            palette.amber,
                            alpha: 0.45,
                            blur: 16,
                            y: 4,
                            spread: -2,
                          )
                        : null,
                  ),
                ),
              ),
              // Page badge while scrubbing
              if (_dragging)
                Positioned(
                  top: badgeTop,
                  right: 24,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: ShapeDecoration(
                      shape: Expressive.shape(
                        14,
                        side: BorderSide(color: rimColor, width: 1.2),
                      ),
                      color: cardColor,
                      shadows: Expressive.shadow(
                        palette.navy,
                        alpha: 0.4,
                        blur: 16,
                        y: 6,
                        spread: -4,
                      ),
                    ),
                    child: Text(
                      '${widget.currentPage.value} / ${widget.pageCount}',
                      style: textTheme.labelLarge?.copyWith(
                        color: palette.tan,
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
        borderRadius: BorderRadius.circular(16),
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
                color: palette.amber,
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
                color: palette.amber,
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
                onPressed: () {
                  Haptics.tap();
                  onAction();
                },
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
    final textTheme = Theme.of(context).textTheme;
    final palette = context.watch<PaletteController>().palette;

    final cardColor = Color.lerp(palette.navy, palette.tan, 0.055)!;
    final rimColor = Color.lerp(palette.navy, palette.tan, 0.46)!;
    final trackColor = Color.lerp(palette.navy, palette.tan, 0.22)!;
    final metaColor = Color.lerp(palette.tan, palette.navy, 0.22)!;
    final buttonBg = Color.lerp(palette.navy, palette.tan, 0.17)!;

    final hasQuery = query.isNotEmpty;
    final hasMatches = total > 0;
    final position = hasMatches ? index + 1 : 0;
    final shape = Expressive.shape(
      Expressive.radiusXLarge,
      side: BorderSide(color: rimColor, width: 1.5),
    );
    final clipShape = Expressive.shape(Expressive.radiusXLarge);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        decoration: ShapeDecoration(
          shape: shape,
          color: cardColor,
          shadows: Expressive.floatingShadow(
            palette.navy,
            alpha: 0.6,
            blur: 28,
            y: 12,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          shape: clipShape,
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              children: [
                Icon(Icons.search_rounded, size: 20, color: metaColor),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    cursorColor: palette.amber,
                    textInputAction: TextInputAction.search,
                    style: textTheme.bodyLarge?.copyWith(
                      color: palette.tan,
                      fontWeight: FontWeight.w700,
                    ),
                    onChanged: onChanged,
                    onSubmitted: (value) {
                      onSubmitted(value);
                    },
                    decoration: InputDecoration(
                      hintText: 'Find in document',
                      hintStyle: textTheme.bodyLarge?.copyWith(
                        color: metaColor,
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
                      color: palette.amber,
                    ),
                  )
                else if (hasQuery)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: trackColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      hasMatches ? '$position/$total' : 'No matches',
                      style: textTheme.labelLarge?.copyWith(
                        color: hasMatches ? palette.tan : palette.amber,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: buttonBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MiniIconButton(
                        icon: Icons.keyboard_arrow_up_rounded,
                        tooltip: 'Previous match',
                        onPressed: hasMatches ? onPrevious : null,
                        color: palette.tan,
                      ),
                      _MiniIconButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        tooltip: 'Next match',
                        onPressed: hasMatches ? onNext : null,
                        color: palette.tan,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                _CircleIconButton(
                  icon: Icons.close_rounded,
                  onPressed: onClose,
                  tooltip: 'Close find bar',
                  background: buttonBg,
                  foreground: palette.tan,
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
    this.color,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final baseColor = color ?? colorScheme.onSurface;
    final resolved = enabled ? baseColor : baseColor.withValues(alpha: 0.4);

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
            onTap: onPressed == null
                ? null
                : () {
                    Haptics.tap();
                    onPressed!();
                  },
            child: Icon(icon, size: 20, color: resolved),
          ),
        ),
      ),
    );
    if (!enabled) return button;
    return Tooltip(message: tooltip, child: button);
  }
}
