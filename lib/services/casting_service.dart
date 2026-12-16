import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_service.dart';

class CastingService {
  static const String _lastCastUrlKey = 'last_cast_url';
  static const String _lastCastTypeKey = 'last_cast_type';
  static const String _lastCastTimeKey = 'last_cast_time';
  static const String _castHistoryKey = 'cast_history_json';
  static const int _maxHistory = 10;

  final AppService _appService;

  CastingService({AppService? appService})
      : _appService = appService ?? AppService();

  Future> getLastCast() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'url': prefs.getString(_lastCastUrlKey) ?? '',
      'type': prefs.getString(_lastCastTypeKey) ?? 'url',
      'timestamp': prefs.getString(_lastCastTimeKey) ?? '',
    };
  }

  Future<List>> getHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_castHistoryKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  String? _mimeForType(String type, String url) {
    final lowerUrl = url.toLowerCase();
    if (type == 'video' || type == 'stream') {
      if (lowerUrl.endsWith('.m3u8')) return 'application/x-mpegURL';
      if (lowerUrl.endsWith('.mp4')) return 'video/mp4';
      return 'video/*';
    }
    if (type == 'image') {
      return 'image/*';
    }
    return null;
  }

  Future> castMedia({
    required String url,
    String type = 'url',
  }) async {
    final cleanUrl = url.trim();
    final cleanType = type.trim().isEmpty ? 'url' : type.trim().toLowerCase();

    if (cleanUrl.isEmpty) {
      return {
        'ok': false,
        'error': 'url is required',
      };
    }

    final prefs = await SharedPreferences.getInstance();
    final nowIso = DateTime.now().toIso8601String();
    await prefs.setString(_lastCastUrlKey, cleanUrl);
    await prefs.setString(_lastCastTypeKey, cleanType);
    await prefs.setString(_lastCastTimeKey, nowIso);
    await prefs.setString('remote_clipboard_text', cleanUrl);

    final history = await getHistory();
    history.insert(0, {
      'url': cleanUrl,
      'type': cleanType,
      'timestamp': nowIso,
    });
    if (history.length > _maxHistory) {
      history.removeRange(_maxHistory, history.length);
    }
    await prefs.setString(_castHistoryKey, jsonEncode(history));

    var openedExternal = false;
    String? launchError;

    try {
      openedExternal = await _appService.viewUrl(
        cleanUrl,
        mimeType: _mimeForType(cleanType, cleanUrl),
      );
    } catch (e) {
      launchError = '$e';
    }

    return {
      'ok': true,
      'url': cleanUrl,
      'type': cleanType,
      'timestamp': nowIso,
      'openedExternal': openedExternal,
      'historyCount': history.length,
      if (launchError != null) 'launchNote': launchError,
    };
  }
}
