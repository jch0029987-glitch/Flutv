import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'app_service.dart';
import 'app_update_service.dart';
import 'casting_service.dart';

class WebServerService {
  HttpServer? _server;
  bool _isStarting = false;

  final AppService _appService;
  final AppUpdateService _updateService;
  final CastingService _castingService;

  WebServerService({
    AppService? appService,
    AppUpdateService? updateService,
    CastingService? castingService,
  })  : _appService = appService ?? AppService(),
        _updateService = updateService ?? AppUpdateService(),
        _castingService = castingService ?? CastingService();

  static const String _repoOwner = 'jch0029987-glitch';
  static const String _repoName = 'Flutv';
  static const String _branch = 'main';
  static const int _defaultPort = 8080;

  int? get port => _server?.port;
  bool get isRunning => _server != null;

  Future<String> _getCurrentVersionString() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isEmpty) return '';
      return info.buildNumber.isNotEmpty
          ? '${info.version}+${info.buildNumber}'
          : info.version;
    } catch (_) {
      return '';
    }
  }

  _parseBodyMap(Request request) async {
    final payload = await request.readAsString();
    if (payload.trim().isEmpty) return <String, dynamic>{};

    final contentType = request.headers['content-type'] ?? '';
    if (contentType.contains('application/json')) {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) return decoded;
    }

    final params = Uri.splitQueryString(payload);
    return Map<String, dynamic>.from(params);
  }

  Response _json(Object payload, {int statusCode = 200}) {
    return Response(
      statusCode,
      body: jsonEncode(payload),
      headers: {'Content-Type': 'application/json; charset=utf-8'},
    );
  }

  Future<void> startServer({int port = _defaultPort}) async {
    if (_server != null || _isStarting) return;
    _isStarting = true;

    final router = Router();

    router.get('/api/status', (Request request) async {
      final prefs = await SharedPreferences.getInstance();
      final dir = await getExternalStorageDirectory();
      final hasIndex =
          dir != null && await File('${dir.path}/www/index.html').exists();
      final version = await _getCurrentVersionString();

      return _json({
        'status': 'ok',
        'port': _server?.port ?? port,
        'version': version,
        'hasCachedWebUi': hasIndex,
        'customWallpaper': prefs.getString('custom_wallpaper') ?? '',
        'remoteText': prefs.getString('remote_clipboard_text') ?? '',
        'lastCast': await _castingService.getLastCast(),
      });
    });

    router.get('/api/apps', (Request request) async {
      try {
        final apps = await _appService.getInstalledApps();
        final list = apps
            .map((app) => {
                  'name': app.name,
                  'packageName': app.packageName,
                })
            .toList();
        return _json({'ok': true, 'apps': list});
      } catch (e) {
        return _json({'ok': false, 'error': '$e'}, statusCode: 500);
      }
    });

    router.post('/api/launch', (Request request) async {
      try {
        final body = await _parseBodyMap(request);
        final packageName = (body['packageName'] ?? '').toString().trim();
        if (packageName.isEmpty) {
          return _json(
            {'ok': false, 'error': 'packageName is required'},
            statusCode: 400,
          );
        }

        await _appService.launchApp(packageName);
        return _json({'ok': true, 'launched': packageName});
      } catch (e) {
        return _json(
          {'ok': false, 'error': 'Launch failed: $e'},
          statusCode: 500,
        );
      }
    });

    router.post('/api/uninstall', (Request request) async {
      try {
        final body = await _parseBodyMap(request);
        final packageName = (body['packageName'] ?? '').toString().trim();
        if (packageName.isEmpty) {
          return _json(
            {'ok': false, 'error': 'packageName is required'},
            statusCode: 400,
          );
        }

        final launched = await _appService.uninstallApp(packageName);
        return _json({'ok': launched, 'packageName': packageName});
      } catch (e) {
        return _json(
          {'ok': false, 'error': 'Uninstall failed: $e'},
          statusCode: 500,
        );
      }
    });

    router.post('/api/wallpaper', (Request request) async {
      try {
        final body = await _parseBodyMap(request);
        final wallpaperUrl =
            (body['url'] ?? body['wallpaper'] ?? '').toString().trim();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('custom_wallpaper', wallpaperUrl);

        return _json({'ok': true, 'customWallpaper': wallpaperUrl});
      } catch (e) {
        return Response.badRequest(body: 'Invalid wallpaper request: $e');
      }
    });

    router.post('/api/send-text', (Request request) async {
      try {
        final body = await _parseBodyMap(request);
        final text = (body['text'] ?? '').toString();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('remote_clipboard_text', text);
        return _json({'ok': true, 'remoteText': text});
      } catch (e) {
        return Response.badRequest(body: 'Invalid text request: $e');
      }
    });

    router.post('/api/cast', (Request request) async {
      try {
        final body = await _parseBodyMap(request);
        final castUrl = (body['url'] ?? '').toString().trim();
        final castType = (body['type'] ?? 'url').toString().trim();

        final result = await _castingService.castMedia(
          url: castUrl,
          type: castType,
        );

        if (result['ok'] != true) {
          return _json(result, statusCode: 400);
        }

        return _json(result);
      } catch (e) {
        return _json(
          {'ok': false, 'error': 'Cast failed: $e'},
          statusCode: 500,
        );
      }
    });

    router.get('/api/cast/history', (Request request) async {
      final history = await _castingService.getHistory();
      return _json({'ok': true, 'history': history});
    });

    router.post('/api/update-check', (Request request) async {
      final body = await _parseBodyMap(request);
      final overrideVersion = (body['currentVersion'] ?? '').toString().trim();
      final version = overrideVersion.isNotEmpty
          ? overrideVersion
          : await _getCurrentVersionString();

      if (version.isEmpty) {
        return _json(
          {
            'ok': false,
            'error': 'Could not detect currentVersion.',
          },
          statusCode: 400,
        );
      }

      String lastStatus = 'Triggered manual update check (cache bypassed).';
      String? title;
      String? notes;

      await _updateService.checkForUpdates(
        version,
        forceRefresh: true,
        onProgress: (progress, statusText, {releaseTitle, releaseNotes}) {
          lastStatus = statusText;
          title = releaseTitle ?? title;
          notes = releaseNotes ?? notes;
        },
      );

      return _json({
        'ok': true,
        'currentVersion': version,
        'bypassedCache': true,
        'status': lastStatus,
        'releaseTitle': title,
        'releaseNotes': notes,
      });
    });

    router.post('/api/sync-ui', (Request request) async {
      await _syncWebUiFromGitHub();
      return _json({'ok': true, 'synced': true});
    });

    router.get('/', (Request request) async {
      try {
        final dir = await getExternalStorageDirectory();
        if (dir != null) {
          final indexFile = File('${dir.path}/www/index.html');
          if (await indexFile.exists()) {
            final content = await indexFile.readAsString();
            return Response.ok(
              content,
              headers: {'Content-Type': 'text/html; charset=utf-8'},
            );
          }
        }

        return Response.ok(
          _fallbackHtml(),
          headers: {'Content-Type': 'text/html; charset=utf-8'},
        );
      } catch (e) {
        return Response.internalServerError(
          body: 'Error loading web root: $e',
        );
      }
    });

    final handler = const Pipeline()
        .addMiddleware(logRequests())
        .addHandler(router.call);

    try {
      _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port);
      print(
        'Flutv Web UI running on http://${_server!.address.address}:${_server!.port}',
      );

      // Sync latest web UI in the background without blocking startup
      _syncWebUiFromGitHub();
    } catch (e) {
      print('Failed to start web server: $e');
    } finally {
      _isStarting = false;
    }
  }

  Future<void> _syncWebUiFromGitHub() async {
    try {
      final url = Uri.parse(
        'https://raw.githubusercontent.com/$_repoOwner/$_repoName/$_branch/web/index.html',
      );
      final response = await http.get(url).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final dir = await getExternalStorageDirectory();
        if (dir != null) {
          final webDir = Directory('${dir.path}/www');
          if (!await webDir.exists()) {
            await webDir.create(recursive: true);
          }

          final indexFile = File('${webDir.path}/index.html');
          await indexFile.writeAsString(response.body);
          print('Successfully synced Web UI from GitHub repository.');
        }
      }
    } catch (e) {
      print(
        'Offline or failed to sync Web UI from GitHub, using cached/fallback version: $e',
      );
    }
  }

  String _fallbackHtml() {
    return '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>FluTV Remote</title>
  <style>
    body { font-family: sans-serif; background: #121212; color: #fff; padding: 20px; max-width: 640px; margin: auto; }
    input, button { padding: 12px; margin-top: 10px; border-radius: 8px; border: 0; font-size: 15px; }
    input { width: 100%; box-sizing: border-box; background: #222; color: #fff; }
    button { background: #2979ff; color: #fff; font-weight: bold; cursor: pointer; margin-right: 8px; }
    .apps { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
    .apps button { margin: 0; background: #252932; border: 1px solid #3a4050; }
    pre { background: #1b1b1b; padding: 12px; border-radius: 8px; overflow-x: auto; font-size: 13px; margin-top: 14px; }
  </style>
</head>
<body>
  <h2>FluTV Remote Control</h2>
  <div>
    <button onclick="manualUpdate()">Manual Update Check (Skip 30m Cache)</button>
    <button onclick="refreshStatus()">Refresh Status</button>
    <button onclick="loadApps()">Load Apps</button>
    <button onclick="loadCastHistory()">Cast History</button>
  </div>

  <form id="castForm">
    <label for="castUrl">Cast Video / Stream / Image URL</label>
    <input id="castUrl" name="castUrl" type="text" placeholder="https://...mp4 or stream URL" />
    <label for="castType">Cast Type</label>
    <input id="castType" name="castType" type="text" value="video" placeholder="video, image, or url" />
    <button type="submit">Cast to TV</button>
  </form>

  <form id="wpForm">
    <label for="url">Custom Wallpaper URL or Path</label>
    <input id="url" name="url" type="text" placeholder="https://... or /storage/..." />
    <button type="submit">Update Wallpaper</button>
  </form>

  <form id="textForm">
    <label for="remoteText">Send Text / URL to TV</label>
    <input id="remoteText" name="text" type="text" placeholder="Paste text or stream URL..." />
    <button type="submit">Send to TV</button>
  </form>

  <h3>Installed Apps</h3>
  <div id="apps" class="apps"></div>

  <pre id="status">Loading status...</pre>

  <script>
    const statusEl = document.getElementById('status');
    const show = (data) => statusEl.textContent = JSON.stringify(data, null, 2);

    async function refreshStatus() {
      const res = await fetch('/api/status');
      show(await res.json());
    }

    async function loadCastHistory() {
      const res = await fetch('/api/cast/history');
      show(await res.json());
    }

    async function manualUpdate() {
      statusEl.textContent = 'Checking GitHub releases (bypassing cache)...';
      const res = await fetch('/api/update-check', { method: 'POST' });
      show(await res.json());
    }

    async function loadApps() {
      const res = await fetch('/api/apps');
      const data = await res.json();
      const container = document.getElementById('apps');
      container.innerHTML = '';
      (data.apps || []).forEach(app => {
        const btn = document.createElement('button');
        btn.textContent = app.name;
        btn.type = 'button';
        btn.onclick = () => launchApp(app.packageName);
        container.appendChild(btn);
      });
    }

    async function launchApp(packageName) {
      const res = await fetch('/api/launch', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ packageName })
      });
      show(await res.json());
    }

    document.getElementById('castForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const res = await fetch('/api/cast', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          url: document.getElementById('castUrl').value,
          type: document.getElementById('castType').value || 'url'
        })
      });
      show(await res.json());
    });

    document.getElementById('wpForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const res = await fetch('/api/wallpaper', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: document.getElementById('url').value })
      });
      show(await res.json());
    });

    document.getElementById('textForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const res = await fetch('/api/send-text', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ text: document.getElementById('remoteText').value })
      });
      show(await res.json());
    });

    refreshStatus();
    loadApps();
  </script>
</body>
</html>
''';
  }

  Future<void> stopServer() async {
    await _server?.close(force: true);
    _server = null;
  }
}
