import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import '../theme/palette.dart';
import '../widgets/app_background.dart';
import '../widgets/local_address_card.dart';
import '../widgets/window_controls.dart';
import 'config_screen.dart';

/// Shown on later launches while connecting, and after a dropped or failed
/// connection. Offers retry and edit actions.
class ConnectingScreen extends StatelessWidget {
  const ConnectingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final busy = app.phase == Phase.connecting;

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: GlassBar(palette: AppScope.of(context).palette),
        title: Text(S.t('appTitle')),
        actions: [WindowControls(palette: AppScope.of(context).palette)],
      ),
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(Icons.hub_outlined, size: 56, color: p.accent),
                      const SizedBox(height: 16),
                      if (busy) ...[
                        const Center(child: CircularProgressIndicator()),
                        const SizedBox(height: 14),
                        Text(
                          app.progress ?? S.t('connecting'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.textMuted),
                        ),
                      ] else ...[
                        Text(
                          app.error ?? S.t('connectFailed'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.danger),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                onPressed: app.retry,
                                child: Text(S.t('retry')),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => const ConfigScreen(isSetup: false),
                                    ),
                                  );
                                },
                                child: Text(S.t('editSettings')),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (app.localAddress != null) ...[
                        const SizedBox(height: 24),
                        LocalAddressCard(address: app.localAddress!),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
