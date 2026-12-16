import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/app_update_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final AppUpdateService _updateService = AppUpdateService();
  final TextEditingController _wallpaperController = TextEditingController();

  bool _isCheckingUpdate = false;
  double _progress = 0.0;
  String _statusMessage = '';
  String _releaseTitle = '';
  String _releaseNotes = '';

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _wallpaperController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _wallpaperController.text = prefs.getString('custom_wallpaper') ?? '';
    });
  }

  Future<void> _saveWallpaper(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_wallpaper', path);
    if (!mounted) return;
    setState(() {
      _statusMessage = 'Wallpaper saved successfully!';
    });
  }

  Future<void> _manualUpdateCheck({bool forceRefresh = true}) async {
    setState(() {
      _isCheckingUpdate = true;
      _progress = 0.0;
      _releaseTitle = '';
      _releaseNotes = '';
      _statusMessage = forceRefresh
          ? 'Checking GitHub updates (bypassing 30m cache)...'
          : 'Checking for updates...';
    });

    try {
      final info = await PackageInfo.fromPlatform();
      final String currentVersion = info.buildNumber.isNotEmpty
          ? '${info.version}+${info.buildNumber}'
          : info.version;

      await _updateService.checkForUpdates(
        currentVersion,
        forceRefresh: forceRefresh,
        onProgress: (progress, statusText, {releaseTitle, releaseNotes}) {
          if (!mounted) return;
          setState(() {
            _progress = progress.clamp(0.0, 1.0);
            final int percent = (_progress * 100).toInt();
            _statusMessage = percent > 0 && _progress < 1.0
                ? '$statusText ($percent%)'
                : statusText;
            if (releaseTitle != null && releaseTitle.isNotEmpty) {
              _releaseTitle = releaseTitle;
            }
            if (releaseNotes != null && releaseNotes.isNotEmpty) {
              _releaseNotes = releaseNotes;
            }
          });
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Failed to check or download update: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final double? indicatorValue =
        (_progress > 0.0 && _progress < 1.0) ? _progress : null;

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Launcher Settings',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(40.0),
        child: ListView(
          children: [
            const Text(
              'System & Updates',
              style: TextStyle(
                color: Colors.blueAccent,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            _buildTvButton(
              label: _isCheckingUpdate
                  ? 'Processing Update...'
                  : 'Check for GitHub Updates (Bypass 30m Cache)',
              onPressed: _isCheckingUpdate
                  ? null
                  : () => _manualUpdateCheck(forceRefresh: true),
            ),
            const SizedBox(height: 30),
            const Text(
              'Custom Background',
              style: TextStyle(
                color: Colors.blueAccent,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _wallpaperController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Enter Image URL or File Path',
                hintStyle: const TextStyle(color: Colors.white54),
                filled: true,
                fillColor: const Color(0xFF222222),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildTvButton(
              label: 'Save Wallpaper',
              onPressed: () => _saveWallpaper(_wallpaperController.text.trim()),
            ),
            const SizedBox(height: 30),
            if (_releaseNotes.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1C),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_releaseTitle.isNotEmpty) ...[
                      Text(
                        _releaseTitle,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      _releaseNotes,
                      maxLines: 10,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
            if (_statusMessage.isNotEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _statusMessage,
                    style: const TextStyle(color: Colors.greenAccent, fontSize: 14),
                  ),
                  if (_isCheckingUpdate) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: indicatorValue,
                      backgroundColor: Colors.white24,
                      valueColor:
                          const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTvButton({
    required String label,
    required VoidCallback? onPressed,
  }) {
    return Focus(
      onKeyEvent: (node, event) {
        if (onPressed != null &&
            event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space)) {
          onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Builder(
        builder: (context) {
          final bool isFocused = Focus.of(context).hasFocus;
          return InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(10),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
              decoration: BoxDecoration(
                color: isFocused ? Colors.blue : const Color(0xFF222222),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isFocused ? Colors.white : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    color: onPressed == null ? Colors.white54 : Colors.white,
                    fontSize: 16,
                    fontWeight: isFocused ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
