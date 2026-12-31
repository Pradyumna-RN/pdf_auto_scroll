import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pdfx/pdfx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/pdf_intent_service.dart';

/// Holds the open PDF, the reading speed and the play/pause state.
///
/// Speed is expressed as a multiplier where `1.0x` scrolls exactly one
/// full page per minute. Higher values read faster, lower values slower.
class PdfViewerProvider extends ChangeNotifier {
  static const double minSpeed = 0.25;
  static const double maxSpeed = 4.0;
  static const double defaultSpeed = 1.0;

  /// Fast-forward is a temporary speed boost layered over the normal reading
  /// speed. The quick button jumps to [defaultFastForwardSpeed] unless the
  /// user picks another value from 1x to 20x.
  static const double minFastForwardSpeed = 1.0;
  static const double maxFastForwardSpeed = 20.0;
  static const double defaultFastForwardSpeed = 4.0;
  static const List<double> fastForwardSpeeds = <double>[
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
    17,
    18,
    19,
    20,
  ];

  static const String _speedKey = 'pdf_reading_speed';
  static const String _fastForwardSpeedKey = 'pdf_fast_forward_speed';
  static const String _pathKey = 'pdf_last_path';
  static const String _scrollPrefix = 'pdf_scroll_';
  static const String _pageKey = 'pdf_last_page';
  static const String _pageCountKey = 'pdf_last_page_count';
  static const String _progressKey = 'pdf_last_progress';

  /// Width (in pixels) each PDF page is rasterised at. High enough for
  /// crisp text on phones without blowing up memory for long documents.
  static const double _renderWidth = 1200;

  static const double _fallbackAspectRatio = 0.707; // ~A4 portrait

  SharedPreferences? _prefs;

  PdfDocument? _document;
  List<double> _aspectRatios = const <double>[];
  String? _filePath;
  String _fileName = '';
  String? _recentPath;
  String _recentFileName = '';
  int _recentPage = 1;
  int _recentPageCount = 0;
  double _recentProgress = 0;
  bool _isLoading = false;
  String? _errorMessage;
  double _normalSpeed = defaultSpeed;
  double _fastForwardSpeed = defaultFastForwardSpeed;
  bool _fastForwarding = false;
  bool _fastForwardHeld = false;
  bool _isRunning = false;
  int _documentRevision = 0;
  int _externalOpenRevision = 0;
  int _preparedPages = 0;
  int _totalPages = 0;

  final Map<int, Future<PdfPageImage>> _imageCache =
      <int, Future<PdfPageImage>>{};
  Future<void> _renderQueue = Future<void>.value();

  // ---------------------------------------------------------------------------
  // Getters
  // ---------------------------------------------------------------------------

  bool get hasDocument => _document != null;
  PdfDocument? get document => _document;
  bool get isLoading => _isLoading;
  bool get isRunning => _isRunning;
  String? get errorMessage => _errorMessage;
  String? get filePath => _filePath;
  String get fileName => _fileName.isEmpty ? 'No document' : _fileName;
  String get documentTitle => _fileName.isEmpty ? 'PDF Reader' : _fileName;

  /// The most recently opened PDF, available even before it is opened again.
  String? get recentPath => _recentPath;
  String get recentFileName => _recentFileName;
  bool get hasRecentDocument => _recentPath != null;

  /// The page the recent document was last left on (1-based).
  int get recentPage => _recentPage;

  /// Total pages of the recent document, or 0 when unknown.
  int get recentPageCount => _recentPageCount;

  /// Reading progress (0..1) of the recent document.
  double get recentProgress => _recentProgress;

  /// Increments every time a new document is ready so the UI can reset.
  int get documentRevision => _documentRevision;

  /// Increments when a PDF is opened from outside the app (intent), so the
  /// home screen can take the reader straight to it.
  int get externalOpenRevision => _externalOpenRevision;

  int get pageCount => _document?.pagesCount ?? 0;

  /// Number of pages whose dimensions have been measured while opening.
  int get preparedPages => _preparedPages;

  /// Total pages of the document currently being prepared.
  int get totalPages => _totalPages;

  /// 0..1 while a document is being prepared.
  double get preparationProgress =>
      _totalPages == 0 ? 0 : (_preparedPages / _totalPages).clamp(0.0, 1.0);

  /// Width / height for every page. Used to lay pages out before rendering.
  List<double> get aspectRatios => _aspectRatios;

  /// Effective scrolling speed: the fast-forward speed while fast-forward is
  /// engaged (either latched with a tap or held down), otherwise the normal
  /// reading speed.
  double get speed => isFastForwarding ? _fastForwardSpeed : _normalSpeed;

  /// The reading speed configured by the slider / +/- controls.
  double get normalSpeed => _normalSpeed;

  double get fastForwardSpeed => _fastForwardSpeed;

  /// Whether fast-forward is currently boosting the speed, either latched on
  /// by a tap or temporarily held down.
  bool get isFastForwarding => _fastForwarding || _fastForwardHeld;

  /// Whether fast-forward was latched on by a tap (as opposed to held).
  bool get isFastForwardLatched => _fastForwarding;

  String get fastForwardSpeedLabel =>
      _formatFastForwardSpeed(_fastForwardSpeed);

  /// Seconds needed to scroll one full page at the current speed.
  double get secondsPerPage => 60.0 / speed;

  String get speedLabel => '${speed.toStringAsFixed(2)}×';

  String get paceLabel {
    final seconds = secondsPerPage.round();
    if (seconds < 60) return '$seconds sec / page';
    final minutes = seconds ~/ 60;
    final rest = seconds % 60;
    if (rest == 0) return '$minutes min / page';
    return '$minutes min ${rest}s / page';
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  /// Loads saved settings and remembers the last document for the home screen.
  ///
  /// A PDF passed in by Android (opened from a file manager, download, browser,
  /// etc.) is opened immediately; otherwise the home screen is shown.
  Future<void> initialize() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _normalSpeed = (_prefs?.getDouble(_speedKey) ?? defaultSpeed)
          .clamp(minSpeed, maxSpeed)
          .toDouble();
      _fastForwardSpeed =
          (_prefs?.getDouble(_fastForwardSpeedKey) ?? defaultFastForwardSpeed)
              .clamp(minFastForwardSpeed, maxFastForwardSpeed)
              .toDouble();
      _fastForwarding = false;
      _fastForwardHeld = false;

      final storedPath = _prefs?.getString(_pathKey);
      if (storedPath != null && File(storedPath).existsSync()) {
        _recentPath = storedPath;
        _recentFileName = _baseName(storedPath);
        _recentPage = (_prefs?.getInt(_pageKey) ?? 1).clamp(1, 1 << 30);
        _recentPageCount = _prefs?.getInt(_pageCountKey) ?? 0;
        _recentProgress = (_prefs?.getDouble(_progressKey) ?? 0).clamp(
          0.0,
          1.0,
        );
      }
      notifyListeners();

      final intents = PdfIntentService.instance;
      intents.onPdfOpened = (path) {
        stop();
        unawaited(_openFromIntent(path));
      };
      intents.listen();

      // Let the first frame settle before kicking off a heavy document.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final openingPath = await intents.initialFile();
      if (openingPath != null) {
        await _openFromIntent(openingPath);
      }
    } catch (error) {
      debugPrint('Failed to restore state: $error');
    }
  }

  Future<void> _openFromIntent(String path) async {
    await openFile(path);
    if (hasDocument) {
      _externalOpenRevision++;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Document handling
  // ---------------------------------------------------------------------------

  Future<void> openFile(String path) async {
    if (_isLoading) return;

    final file = File(path);
    if (!await file.exists()) {
      _errorMessage = 'That file could not be found.';
      notifyListeners();
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    _isRunning = false;
    _fastForwarding = false;
    _fastForwardHeld = false;
    _preparedPages = 0;
    _totalPages = 0;
    notifyListeners();

    await _releaseDocument();

    try {
      final document = await PdfDocument.openFile(path);
      _totalPages = document.pagesCount;
      notifyListeners();

      // Read page sizes up front so every page can reserve its final layout
      // height. This is what keeps scrolling perfectly stable (no jumping
      // when a page image finishes rendering).
      final ratios = <double>[];
      for (var index = 1; index <= document.pagesCount; index++) {
        final page = await document.getPage(index);
        try {
          final width = page.width;
          final height = page.height;
          ratios.add(
            (width > 0 && height > 0) ? width / height : _fallbackAspectRatio,
          );
        } finally {
          await page.close();
        }
        _preparedPages = index;
        if (index % 8 == 0 || index == document.pagesCount) {
          notifyListeners();
        }
      }

      _document = document;
      _aspectRatios = ratios;
      _filePath = path;
      _fileName = _baseName(path);
      _imageCache.clear();
      _renderQueue = Future<void>.value();
      _documentRevision++;
      _isLoading = false;
      _recentPath = path;
      _recentFileName = _fileName;
      _recentPage = 1;
      _recentPageCount = document.pagesCount;
      _recentProgress = 0;

      unawaited(_prefs?.setString(_pathKey, path) ?? Future<void>.value());
      notifyListeners();
    } catch (error) {
      debugPrint('Failed to open PDF: $error');
      _document = null;
      _aspectRatios = const <double>[];
      _filePath = null;
      _fileName = '';
      _isLoading = false;
      _preparedPages = 0;
      _totalPages = 0;
      _errorMessage = 'This PDF could not be opened.';
      notifyListeners();
    }
  }

  /// Reads the remembered scroll position for [path], as a fraction (0..1)
  /// of the scrollable extent. Returns null when nothing was stored.
  Future<double?> recentScrollFraction(String path) async {
    try {
      await _prefsReady();
      return _prefs?.getDouble('$_scrollPrefix$path');
    } catch (_) {
      return null;
    }
  }

  /// Persists [fraction] (clamped to 0..1) for [path], along with the current
  /// page and page count so the home screen can show reading progress.
  Future<void> rememberScrollFraction(
    String path,
    double fraction, {
    int? page,
    int? pageCount,
  }) async {
    try {
      await _prefsReady();
      final clamped = fraction.clamp(0.0, 1.0).toDouble();
      await _prefs?.setDouble('$_scrollPrefix$path', clamped);
      _recentProgress = clamped;
      if (page != null && page > 0) _recentPage = page;
      if (pageCount != null && pageCount > 0) _recentPageCount = pageCount;
      if (_recentPath == path) {
        await _prefs?.setDouble(_progressKey, clamped);
        await _prefs?.setInt(_pageKey, _recentPage);
        await _prefs?.setInt(_pageCountKey, _recentPageCount);
        notifyListeners();
      }
    } catch (_) {
      // Best effort.
    }
  }

  Future<void> clearScrollFraction(String path) async {
    try {
      await _prefsReady();
      await _prefs?.remove('$_scrollPrefix$path');
      if (_recentPath == path) {
        _recentProgress = 0;
        _recentPage = 1;
        await _prefs?.setDouble(_progressKey, 0);
        await _prefs?.setInt(_pageKey, 1);
        notifyListeners();
      }
    } catch (_) {
      // Not critical.
    }
  }

  Future<void> _prefsReady() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> _releaseDocument() async {
    _imageCache.clear();
    try {
      await _renderQueue;
    } catch (_) {
      // A render that was in flight when the document closed is harmless.
    }
    final document = _document;
    _document = null;
    _aspectRatios = const <double>[];
    if (document != null) {
      try {
        await document.close();
      } catch (_) {
        // Ignore native teardown issues.
      }
    }
  }

  /// Returns the rendered page image for [index] (zero based), serialising
  /// renders because the Android PDF backend cannot render in parallel.
  Future<PdfPageImage> pageImage(int index) {
    return _imageCache.putIfAbsent(index, () {
      final document = _document;
      if (document == null) {
        return Future<PdfPageImage>.error(StateError('No document is open.'));
      }

      final completer = Completer<PdfPageImage>();
      _renderQueue = _renderQueue.then((_) async {
        if (!identical(_document, document)) {
          completer.completeError(StateError('Document was closed.'));
          return;
        }
        try {
          final aspect =
              (index < _aspectRatios.length
                      ? _aspectRatios[index]
                      : _fallbackAspectRatio)
                  .clamp(0.2, 5.0)
                  .toDouble();
          final page = await document.getPage(index + 1);
          try {
            final image = await page.render(
              width: _renderWidth,
              height: _renderWidth / aspect,
              format: PdfPageImageFormat.jpeg,
              backgroundColor: '#ffffff',
              quality: 92,
            );
            if (image == null) {
              throw StateError('Page ${index + 1} could not be rendered.');
            }
            completer.complete(image);
          } finally {
            await page.close();
          }
        } catch (error, stackTrace) {
          completer.completeError(error, stackTrace);
        }
      });
      return completer.future;
    });
  }

  /// Render width used for page images (exposed for cache keys in the UI).
  double get renderWidth => _renderWidth;

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  void start() {
    if (!hasDocument || _isLoading || _isRunning) return;
    _isRunning = true;
    notifyListeners();
  }

  void stop() {
    if (!_isRunning) return;
    _isRunning = false;
    notifyListeners();
  }

  void toggle() {
    if (_isRunning) {
      stop();
    } else {
      start();
    }
  }

  /// Turns latched fast-forward on or off. Toggling off returns to the normal
  /// reading speed without changing it. Also ends any held preview.
  void toggleFastForward() {
    if (!hasDocument || _isLoading) return;
    _fastForwardHeld = false;
    _fastForwarding = !_fastForwarding;
    _restoreDefaultBoostIfIdleAtMin();
    notifyListeners();
  }

  /// Engages or releases the momentary fast-forward preview used while the
  /// button is held down. Releasing returns to the latched state, so holding
  /// is always temporary even when fast-forward was already latched on.
  void setFastForwardHeld(bool held) {
    if (held && (!hasDocument || _isLoading)) return;
    if (_fastForwardHeld == held) return;
    _fastForwardHeld = held;
    if (!held) _restoreDefaultBoostIfIdleAtMin();
    notifyListeners();
  }

  /// Leaves fast-forward mode, if it is engaged, without touching the speeds.
  void exitFastForward() {
    if (!_fastForwarding && !_fastForwardHeld) return;
    _fastForwarding = false;
    _fastForwardHeld = false;
    _restoreDefaultBoostIfIdleAtMin();
    notifyListeners();
  }

  /// A fast-forward speed of 1x is the same as normal reading, so resting
  /// there while fast-forward is off would make the next tap look stuck. Once
  /// fast-forward is fully off (neither latched nor held), snap a leftover 1x
  /// boost back to [defaultFastForwardSpeed] so the next tap boosts to 4x.
  void _restoreDefaultBoostIfIdleAtMin() {
    if (isFastForwarding || _fastForwardSpeed > minFastForwardSpeed + 0.001) {
      return;
    }
    _fastForwardSpeed = defaultFastForwardSpeed;
    unawaited(_saveFastForwardSpeed(defaultFastForwardSpeed));
  }

  /// Chooses the fast-forward speed (clamped to 1x..20x) and engages
  /// fast-forward so the chosen pace takes effect immediately.
  Future<void> setFastForwardSpeed(double value) async {
    final next = value
        .clamp(minFastForwardSpeed, maxFastForwardSpeed)
        .toDouble();
    final changed =
        next != _fastForwardSpeed || !_fastForwarding || _fastForwardHeld;
    _fastForwardSpeed = next;
    _fastForwardHeld = false;
    _fastForwarding = true;
    if (!changed) return;
    notifyListeners();
    await _saveFastForwardSpeed(next);
  }

  /// Updates the fast-forward speed while holding the button without changing
  /// whether fast-forward is latched or held. Used by the swipe-up/down
  /// gesture so releasing the hold still returns to normal speed.
  Future<void> updateFastForwardSpeed(double value) async {
    final next = value
        .clamp(minFastForwardSpeed, maxFastForwardSpeed)
        .toDouble();
    if (next == _fastForwardSpeed) return;
    _fastForwardSpeed = next;
    notifyListeners();
    await _saveFastForwardSpeed(next);
  }

  Future<void> _saveFastForwardSpeed(double value) async {
    try {
      await _prefs?.setDouble(_fastForwardSpeedKey, value);
    } catch (error) {
      debugPrint('Failed to save fast-forward speed: $error');
    }
  }

  /// Changes the normal reading speed, leaving fast-forward mode.
  Future<void> setSpeed(double value) async {
    final next = value.clamp(minSpeed, maxSpeed).toDouble();
    if (next == _normalSpeed && !isFastForwarding) return;
    final speedChanged = next != _normalSpeed;
    _normalSpeed = next;
    _fastForwarding = false;
    _fastForwardHeld = false;
    _restoreDefaultBoostIfIdleAtMin();
    notifyListeners();
    if (!speedChanged) return;
    try {
      await _prefs?.setDouble(_speedKey, next);
    } catch (error) {
      debugPrint('Failed to save speed: $error');
    }
  }

  /// Steps the speed up or down. While fast-forward is active this adjusts the
  /// fast-forward speed, so the displayed speed never jumps back to normal.
  Future<void> nudgeSpeed(double delta) async {
    if (isFastForwarding) {
      await updateFastForwardSpeed(_fastForwardSpeed + delta);
    } else {
      await setSpeed(_normalSpeed + delta);
    }
  }

  @override
  void dispose() {
    _isRunning = false;
    _fastForwarding = false;
    _fastForwardHeld = false;
    unawaited(_releaseDocument());
    super.dispose();
  }

  static String _formatFastForwardSpeed(double value) {
    if (value == value.roundToDouble()) return '${value.round()}×';
    return '${value.toStringAsFixed(2)}×';
  }

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index == -1 ? normalized : normalized.substring(index + 1);
  }
}
