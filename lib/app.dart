import 'package:flutter/material.dart';
import 'services/web_server_service.dart';
import 'ui/screens/home_screen.dart';

class FluTvApp extends StatefulWidget {
  const FluTvApp({super.key});

  @override
  State<FluTvApp> createState() => _FluTvAppState();
}

class _FluTvAppState extends State<FluTvApp> with WidgetsBindingObserver {
  final WebServerService _webServerService = WebServerService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _webServerService.startServer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_webServerService.isRunning) {
      _webServerService.startServer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _webServerService.stopServer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'flutv',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF111111),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}
