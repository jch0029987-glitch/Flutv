import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef UpdateProgressCallback = void Function(
  double progress,
  String statusText, {
  String? releaseTitle,
  String? releaseNotes,
});

class AppUpdateService {
  static const String _repoOwner = 'jch0029987-glitch';
  static const String _repoName = 'Flutv';

  static const String _cacheJsonKey = 'github_release_cache_json';
  static const String _cacheEtagKey = 'github_release_etag';
  static const String _cacheTimeMsKey = 'github_release_last_check_ms';
  static const int _cacheTtlMs = 30 * 60 * 1000; // 30 minutes

  static const String _pendingVersionKey = 'pending_whats_new_version';
  static const String _pendingTitleKey = 'pending_whats_new_title';
  static const String _pendingNotesKey = 'pending_whats_new_notes';

  static String _normalizeVersion(String raw) {
    var v = raw.trim();
    if (v.startsWith('v') || v.startsWith('V')) {
      v = v.substring(1);
    }
    final plusIndex = v.indexOf('+');
    if (plusIndex != -1) {
      v = v.substring(0, plusIndex);
    }
    return v.trim();
  }

  Future<void> manualUpdateCheck(
    String currentVersion, {
    UpdateProgressCallback? onProgress,
  }) {
    return checkForUpdates(
      currentVersion,
      onProgress: onProgress,
      forceRefresh: true,
    );
  }

  Future<void> checkForUpdates(
    String currentVersion, {
    UpdateProgressCallback? onProgress,
    bool forceRefresh = false,
  }) async {
    try {
      onProgress?.call(0.0, 'Checking for updates...');

      final prefs = await SharedPreferences.getInstance();
      final String? cachedJson = prefs.getString(_cacheJsonKey);
      final String? savedEtag = prefs.getString(_cacheEtagKey);
      final int lastCheckMs = prefs.getInt(_cacheTimeMsKey) ?? 0;
      final int nowMs = DateTime.now().millisecondsSinceEpoch;

      // Use cached release metadata within the 30-minute TTL window unless forced
      if (!forceRefresh &&
          cachedJson != null &&
          cachedJson.isNotEmpty &&
          (nowMs - lastCheckMs) < _cacheTtlMs) {
        final decoded = jsonDecode(cachedJson);
        if (decoded is Map<String, dynamic>) {
          await _processReleaseData(
            decoded,
            currentVersion,
            onProgress,
            fromCache: true,
          );
          return;
        }
      }

      final url = Uri.parse(
        'https://api.github.com/repos/$_repoOwner/$_repoName/releases/latest',
      );
      final headers = <String, String>{
        'Accept': 'application/vnd.github+json',
        if (savedEtag != null && savedEtag.isNotEmpty) 'If-None-Match': savedEtag,
      };

      final response = await http.get(url, headers: headers);
      await prefs.setInt(_cacheTimeMsKey, nowMs);

      if (response.statusCode == 200) {
        final String? newEtag = response.headers['etag'];
        if (newEtag != null && newEtag.isNotEmpty) {
          await prefs.setString(_cacheEtagKey, newEtag);
        }
        await prefs.setString(_cacheJsonKey, response.body);

        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          await _processReleaseData(decoded, currentVersion, onProgress);
        } else {
          onProgress?.call(1.0, 'Unexpected release format.');
        }
      } else if (response.statusCode == 304) {
        if (cachedJson != null && cachedJson.isNotEmpty) {
          final decoded = jsonDecode(cachedJson);
          if (decoded is Map<String, dynamic>) {
            await _processReleaseData(
              decoded,
              currentVersion,
              onProgress,
              fromCache: true,
            );
            return;
          }
        }
        onProgress?.call(1.0, 'App is already up to date.');
      } else if (response.statusCode == 403 || response.statusCode == 429) {
        if (cachedJson != null && cachedJson.isNotEmpty) {
          final decoded = jsonDecode(cachedJson);
          if (decoded is Map<String, dynamic>) {
            await _processReleaseData(
              decoded,
              currentVersion,
              onProgress,
              fromCache: true,
              rateLimited: true,
            );
            return;
          }
        }
        onProgress?.call(
          1.0,
          'GitHub rate limit reached. Try again later.',
        );
      } else {
        onProgress?.call(
          1.0,
          'Failed to check for updates (HTTP ${response.statusCode}).',
        );
      }
    } catch (e) {
      onProgress?.call(1.0, 'Update check failed: $e');
    }
  }

  Future<void> _processReleaseData(
    Map<String, dynamic> data,
    String currentVersion,
    UpdateProgressCallback? onProgress, {
    bool fromCache = false,
    bool rateLimited = false,
  }) async {
    final String latestTag = (data['tag_name'] ?? '').toString().trim();
    final String releaseTitle = (data['name'] ?? latestTag).toString().trim();
    final String releaseNotes = (data['body'] ?? '').toString().trim();
    final String suffix = rateLimited
        ? ' (cached due to rate limit)'
        : (fromCache ? ' (cached)' : '');

    final String normalizedLatest = _normalizeVersion(latestTag);
    final String normalizedCurrent = _normalizeVersion(currentVersion);

    if (normalizedLatest.isNotEmpty && normalizedLatest != normalizedCurrent) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pendingVersionKey, latestTag);
      await prefs.setString(_pendingTitleKey, releaseTitle);
      await prefs.setString(_pendingNotesKey, releaseNotes);

      onProgress?.call(
        0.0,
        'New version found ($latestTag)$suffix. Preparing download...',
        releaseTitle: releaseTitle,
        releaseNotes: releaseNotes,
      );

      final assets = (data['assets'] as List?) ?? [];
      Map<String, dynamic>? apkAsset;
      for (final item in assets) {
        if (item is Map<String, dynamic> &&
            item['name'].toString().endsWith('.apk')) {
          apkAsset = item;
          break;
        }
      }

      if (apkAsset != null) {
        final String downloadUrl =
            (apkAsset['browser_download_url'] ?? '').toString();
        await _downloadAndInstall(
          downloadUrl,
          onProgress,
          releaseTitle: releaseTitle,
          releaseNotes: releaseNotes,
        );
      } else {
        onProgress?.call(
          1.0,
          'No APK asset found in release$suffix.',
          releaseTitle: releaseTitle,
          releaseNotes: releaseNotes,
        );
      }
    } else {
      onProgress?.call(
        1.0,
        'App is already up to date$suffix.',
        releaseTitle: releaseTitle,
        releaseNotes: releaseNotes,
      );
    }
  }

  Future<void> _downloadAndInstall(
    String url,
    UpdateProgressCallback? onProgress, {
    String? releaseTitle,
    String? releaseNotes,
  }) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      final streamedResponse = await client.send(request);

      if (streamedResponse.statusCode == 200) {
        final contentLength = streamedResponse.contentLength ?? 0;
        final dir = await getExternalStorageDirectory();
        if (dir == null) {
          onProgress?.call(
            1.0,
            'Storage directory unavailable.',
            releaseTitle: releaseTitle,
            releaseNotes: releaseNotes,
          );
          return;
        }

        final filePath = '${dir.path}/update.apk';
        final file = File(filePath);
        final sink = file.openWrite();
        int downloadedBytes = 0;

        await streamedResponse.stream.forEach((chunk) {
          sink.add(chunk);
          downloadedBytes += chunk.length;

          if (contentLength > 0) {
            final double progress = downloadedBytes / contentLength;
            onProgress?.call(
              progress,
              'Downloading update...',
              releaseTitle: releaseTitle,
              releaseNotes: releaseNotes,
            );
          }
        });

        await sink.flush();
        await sink.close();

        onProgress?.call(
          1.0,
          'Download complete! Opening installer...',
          releaseTitle: releaseTitle,
          releaseNotes: releaseNotes,
        );
        await OpenFilex.open(filePath);
      } else {
        onProgress?.call(
          1.0,
          'Download failed (HTTP ${streamedResponse.statusCode}).',
          releaseTitle: releaseTitle,
          releaseNotes: releaseNotes,
        );
      }
    } catch (e) {
      onProgress?.call(
        1.0,
        'Download failed: $e',
        releaseTitle: releaseTitle,
        releaseNotes: releaseNotes,
      );
    } finally {
      client.close();
    }
  }
}
