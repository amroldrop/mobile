import 'dart:convert';
import 'dart:io';

import '../core/constants.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.currentVersion,
    required this.releaseUrl,
    required this.downloadUrl,
  });

  final String latestVersion;
  final String currentVersion;
  final String releaseUrl;
  final String downloadUrl;
}

/// Checks GitHub Releases for a newer Android APK version without blocking offline use.
class AppUpdateService {
  /// Compares semantic versions like `v0.4.1` and `0.4.0+4`.
  static bool isNewerVersion(String latestRaw, String currentRaw) {
    final latest = _parseSemver(latestRaw);
    final current = _parseSemver(currentRaw);
    if (latest == null || current == null) return false;
    for (var i = 0; i < 3; i++) {
      if (latest[i] > current[i]) return true;
      if (latest[i] < current[i]) return false;
    }
    return false;
  }

  static List<int>? _parseSemver(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx >= 0) s = s.substring(0, dashIdx);
    final parts = s.split('.');
    if (parts.isEmpty) return null;
    final out = <int>[0, 0, 0];
    for (var i = 0; i < 3 && i < parts.length; i++) {
      final n = int.tryParse(parts[i]);
      if (n == null) return null;
      out[i] = n;
    }
    return out;
  }

  static String? selectBestApkUrl(
    List<dynamic> assets,
    List<String> supportedAbis,
  ) {
    final apkAssets = <Map<String, dynamic>>[];
    for (final a in assets) {
      if (a is Map<String, dynamic>) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        final url = a['browser_download_url'] as String? ?? '';
        if (name.endsWith('.apk') && url.isNotEmpty) {
          apkAssets.add(a);
        }
      }
    }
    if (apkAssets.isEmpty) return null;

    for (final abi in supportedAbis) {
      final needle = abi.toLowerCase();
      for (final a in apkAssets) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.contains(needle)) {
          return a['browser_download_url'] as String;
        }
      }
    }
    for (final a in apkAssets) {
      final name = (a['name'] as String? ?? '').toLowerCase();
      if (name.contains('arm64-v8a') || name.contains('universal')) {
        return a['browser_download_url'] as String;
      }
    }
    return apkAssets.first['browser_download_url'] as String;
  }

  Future<AppUpdateInfo?> checkForUpdate({
    required String currentVersion,
    List<String> supportedAbis = const ['arm64-v8a', 'armeabi-v7a'],
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(
        Uri.parse(DropLinkConstants.githubMobileLatestReleaseApi),
      );
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(HttpHeaders.userAgentHeader, 'AmrolDrop-Android/$currentVersion');
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;

      final body = await utf8.decodeStream(res);
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      if (json['draft'] == true || json['prerelease'] == true) return null;

      final tagName = (json['tag_name'] as String? ?? '').trim();
      if (tagName.isEmpty || !isNewerVersion(tagName, currentVersion)) {
        return null;
      }

      final htmlUrl = (json['html_url'] as String? ??
              DropLinkConstants.githubMobileReleasesUrl)
          .trim();
      final assets = json['assets'] as List<dynamic>? ?? const [];
      final apkUrl = selectBestApkUrl(assets, supportedAbis) ?? htmlUrl;

      return AppUpdateInfo(
        latestVersion: tagName.startsWith('v') ? tagName.substring(1) : tagName,
        currentVersion: currentVersion,
        releaseUrl: htmlUrl,
        downloadUrl: apkUrl,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
