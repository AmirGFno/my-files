import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app/app_controller.dart';
import 'i18n/strings.dart';
import 'screens/config_screen.dart';
import 'screens/connecting_screen.dart';
import 'screens/rooms_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LocalChatApp());
}

class LocalChatApp extends StatefulWidget {
  const LocalChatApp({super.key});

  @override
  State<LocalChatApp> createState() => _LocalChatAppState();
}

class _LocalChatAppState extends State<LocalChatApp> {
  final AppController _controller = AppController();

  @override
  void initState() {
    super.initState();
    _controller.init();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      controller: _controller,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final c = _controller;
          return MaterialApp(
            title: S.t('appTitle'),
            debugShowCheckedModeBanner: false,
            theme: c.palette.toThemeData(c.resolvedFont),
            // Smoothly animate theme switches.
            builder: (context, child) => AnimatedTheme(
              data: Theme.of(context),
              child: child ?? const SizedBox.shrink(),
            ),
            // The locale also sets text direction: Persian is RTL, English LTR.
            locale: Locale(c.language),
            supportedLocales: const [Locale('fa'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const RootGate(),
          );
        },
      ),
    );
  }
}

/// Picks the first screen from the connection state:
/// - loading: splash
/// - connected: rooms
/// - never connected (no saved host): first-run setup form
/// - otherwise: connecting / retry screen
class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.phase == Phase.loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (app.phase == Phase.connected) {
      return const RoomsScreen();
    }
    if (app.host == null) {
      return const ConfigScreen(isSetup: true);
    }
    return const ConnectingScreen();
  }
}

