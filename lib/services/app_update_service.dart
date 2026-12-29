import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// A GitHub release that is newer than the installed app, with its APK asset.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.tagName,
    required this.notes,
    required this.apkUrl,
    required this.pageUrl,
    required this.sizeBytes,
  });

  /// Numeric version without the leading `v`, e.g. `1.0.1`.
  final String version;
  final String tagName;
  final String notes;
  final String apkUrl;

  /// The release page on GitHub, used as a manual fallback.
  final String pageUrl;
  final int sizeBytes;
}

/// In-app updates delivered through GitHub Releases.
///
/// The app asks GitHub for the latest release, compares its tag with the
/// installed version, downloads the `.apk` asset and hands it to Android's
/// package installer. Everything degrades quietly when offline or when the
/// release has no APK attached.
abstract final class AppUpdateService {
  static const MethodChannel _channel = MethodChannel('pdf_reader/intents');

  static const String repository = 'Pradyumna-RN/pdf_auto_scroll';
  static const String _latestReleaseUrl =
      'https://api.github.com/repos/$repository/releases/latest';
  static const String releasesPageUrl =
      'https://github.com/$repository/releases/latest';

  /// Version reported when the native channel is unavailable (e.g. tests).
  static const String fallbackVersion = '1.0.1';

  /// Disabled under `flutter test`, where real network calls must not happen.
  static bool enabled = !Platform.environment.containsKey('FLUTTER_TEST');

  /// Read the installed app version from the native package manager.
  /// Falls back to [fallbackVersion] only when the channel is truly unavailable.
  static Future<String> currentVersion() async {
    try {
      final version = await _channel.invokeMethod<String>('getAppVersion');
      if (version != null && version.isNotEmpty) return version.trim();
    } catch (_) {
      // MethodChannel failed — use the bundled fallback so the update check
      /// still works offline (it will flag an update if a newer release exists).
    }
    // If we got a valid string, return it; otherwise fall back.
    return fallbackVersion;
  }

  /// Returns the newer release, or `null` when the app is up to date or the
  /// latest release has no APK. Throws on network / API errors.
  static Future<AppUpdate?> check() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .getUrl(Uri.parse(_latestReleaseUrl))
          .timeout(const Duration(seconds: 15));
      request.headers
        ..set(HttpHeaders.userAgentHeader, 'Autoscroll-Android')
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'GitHub returned ${response.statusCode}',
          uri: Uri.parse(_latestReleaseUrl),
        );
      }

      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;

      final tagName = (json['tag_name'] as String? ?? '').trim();
      final version = tagName.replaceFirst(RegExp(r'^[vV]'), '');
      if (version.isEmpty) return null;

      final current = await currentVersion();
      if (!isNewer(version, current)) return null;

      String? apkUrl;
      var size = 0;
      final assets = json['assets'];
      if (assets is List) {
        for (final asset in assets) {
          if (asset is! Map<String, dynamic>) continue;
          final name = (asset['name'] as String? ?? '').toLowerCase();
          final url = asset['browser_download_url'] as String?;
          if (name.endsWith('.apk') && url != null && url.isNotEmpty) {
            apkUrl = url;
            size = (asset['size'] as num?)?.toInt() ?? 0;
            break;
          }
        }
      }
      if (apkUrl == null) return null;

      return AppUpdate(
        version: version,
        tagName: tagName,
        notes: (json['body'] as String? ?? '').trim(),
        apkUrl: apkUrl,
        pageUrl: (json['html_url'] as String?) ?? releasesPageUrl,
        sizeBytes: size,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads [update]'s APK into the app cache and returns its path.
  static Future<String> downloadApk(
    AppUpdate update, {
    void Function(int received, int total)? onProgress,
  }) async {
    final cacheDir = await _channel.invokeMethod<String>('getCacheDir');
    if (cacheDir == null || cacheDir.isEmpty) {
      throw StateError('Storage is not available');
    }
    final dir = Directory('$cacheDir${Platform.pathSeparator}updates');
    await dir.create(recursive: true);
    final file = File(
      '${dir.path}${Platform.pathSeparator}autoscroll-${update.tagName}.apk',
    );

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(Uri.parse(update.apkUrl));
      request.headers.set(HttpHeaders.userAgentHeader, 'Autoscroll-Android');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Download failed (${response.statusCode})',
          uri: Uri.parse(update.apkUrl),
        );
      }
      final total = response.contentLength > 0
          ? response.contentLength
          : update.sizeBytes;
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0 || (total > 0 && received != total)) {
        throw const HttpException('The download was incomplete');
      }
      return file.path;
    } finally {
      client.close(force: true);
    }
  }

  /// Asks Android to install the APK at [path].
  ///
  /// Returns `started` when the system installer opened, or `permission` when
  /// the user must first allow this app to install unknown apps (the settings
  /// screen is opened for them). Call again after granting permission.
  static Future<String> installApk(String path) async {
    final result = await _channel.invokeMethod<String>('installApk', {
      'path': path,
    });
    return result ?? 'started';
  }

  static Future<void> openReleasePage(String url) async {
    await _channel.invokeMethod<bool>('openLink', {'url': url});
  }

  /// True when [remote] is a higher semantic version than [current].
  static bool isNewer(String remote, String current) {
    final a = _parseVersion(remote);
    final b = _parseVersion(current);
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  static List<int> _parseVersion(String value) {
    final core = value.split('+').first.split('-').first;
    final parts = core.split('.');
    final out = <int>[0, 0, 0];
    for (var i = 0; i < 3 && i < parts.length; i++) {
      out[i] = int.tryParse(RegExp(r'^\d+').stringMatch(parts[i]) ?? '') ?? 0;
    }
    return out;
  }
}
