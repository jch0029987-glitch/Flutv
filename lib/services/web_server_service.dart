import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

class WebServerService {
  HttpServer? _server;
  bool _isStarting = false;

  static const String _repoOwner = 'jch0029987-glitch';
  static const String _repoName = 'flutv';
  static const String _branch = 'main';
  static const int _defaultPort = 8080;

  int? get port => _server?.port;
  bool get isRunning => _server != null;

  Future<void> startServer({int port = _defaultPort}) async {
    if (_server != null || _isStarting) return;
    _isStarting = true;

    final router = Router();

    router.get('/api/status', (Request request) async {
      final prefs = await SharedPreferences.getInstance();
      final dir = await getExternalStorageDirectory();
      final hasIndex =
          dir != null && await File('${dir.path}/www/index.html').exists();

      final payload = jsonEncode({
        'status': 'ok',
        'port': _server?.port ?? port,
        'hasCachedWebUi': hasIndex,
        'customWallpaper': prefs.getString('custom_wallpaper') ?? '',
      });

      return Response.ok(
        payload,
        headers: {'Content-Type': 'application/json; charset=utf-8'},
      );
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

    router.post('/api/wallpaper', (Request request) async {
      try {
        final payload = await request.readAsString();
        String wallpaperUrl = '';

        final contentType = request.headers['content-type'] ?? '';
        if (contentType.contains('application/json') && payload.trim().isNotEmpty) {
          final decoded = jsonDecode(payload);
          if (decoded is Map<String, dynamic>) {
            wallpaperUrl = (decoded['url'] ?? '').toString().trim();
          }
        } else {
          final params = Uri.splitQueryString(payload);
          wallpaperUrl = (params['url'] ?? '').trim();
        }

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('custom_wallpaper', wallpaperUrl);

        return Response.ok(
          jsonEncode({'ok': true, 'customWallpaper': wallpaperUrl}),
          headers: {'Content-Type': 'application/json; charset=utf-8'},
        );
      } catch (e) {
        return Response.badRequest(body: 'Invalid wallpaper request: $e');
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
    body { font-family: sans-serif; background: #121212; color: #fff; padding: 24px; max-width: 520px; margin: auto; }
    input, button { width: 100%; padding: 12px; margin-top: 10px; border-radius: 8px; border: 0; font-size: 16px; }
    input { background: #222; color: #fff; }
    button { background: #2979ff; color: #fff; font-weight: bold; }
    pre { background: #1b1b1b; padding: 12px; border-radius: 8px; overflow-x: auto; font-size: 13px; }
  </style>
</head>
<body>
  <h2>FluTV Remote Control</h2>
  <form id="wpForm">
    <label for="url">Custom Wallpaper URL or Path</label>
    <input id="url" name="url" type="text" placeholder="https://... or /storage/..." />
    <button type="submit">Update Wallpaper</button>
  </form>
  <pre id="status">Loading status...</pre>
  <script>
    async function refreshStatus() {
      const res = await fetch('/api/status');
      document.getElementById('status').textContent = JSON.stringify(await res.json(), null, 2);
    }
    document.getElementById('wpForm').addEventListener('submit', async (e) => {
      e.preventDefault();
      const body = new URLSearchParams({ url: document.getElementById('url').value });
      await fetch('/api/wallpaper', { method: 'POST', body });
      refreshStatus();
    });
    refreshStatus();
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
