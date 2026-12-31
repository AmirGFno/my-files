import 'package:flutter/material.dart';

import 'screens/connect_screen.dart';
import 'screens/rooms_screen.dart';
import 'services/ws_service.dart';

void main() {
  runApp(const LocalChatApp());
}

class LocalChatApp extends StatefulWidget {
  const LocalChatApp({super.key});

  @override
  State<LocalChatApp> createState() => _LocalChatAppState();
}

class _LocalChatAppState extends State<LocalChatApp> {
  // One connection for the whole app; it is shared by all screens.
  final WsService _service = WsService();

  @override
  void dispose() {
    _service.disconnect();
    _service.status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'چت محلی',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      // The UI copy is Persian, so lay everything out right-to-left.
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      // Show the connect screen until a connection is established; when the
      // connection drops, the app falls back to it automatically.
      home: ValueListenableBuilder<ConnStatus>(
        valueListenable: _service.status,
        builder: (context, status, _) => status == ConnStatus.connected
            ? RoomsScreen(service: _service)
            : ConnectScreen(service: _service),
      ),
    );
  }
}
