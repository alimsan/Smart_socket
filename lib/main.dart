import 'package:flutter/material.dart';

import 'controllers/socket_controller.dart';
import 'screens/home_screen.dart';
import 'services/cozylife_client.dart';
import 'services/env_config_service.dart';
import 'services/lan_scanner_service.dart';
import 'services/socket_storage_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartSocketApp());
}

class SmartSocketApp extends StatefulWidget {
  const SmartSocketApp({super.key, this.controller});

  final SocketController? controller;

  @override
  State<SmartSocketApp> createState() => _SmartSocketAppState();
}

class _SmartSocketAppState extends State<SmartSocketApp> {
  late final SocketController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      final client = CozyLifeTcpClient();
      _controller = SocketController(
        client: client,
        scanner: LanScannerService(client: client),
        storage: SocketStorageService(),
        envService: EnvConfigService(),
      );
      _ownsController = true;
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF0F172A);
    const surface = Color(0xFF1E293B);
    const accent = Color(0xFF10B981);

    return MaterialApp(
      title: 'Smart Socket',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: background,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          secondary: Color(0xFF38BDF8),
          surface: surface,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: background,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          color: surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
      ),
      home: HomeScreen(controller: _controller),
    );
  }
}
