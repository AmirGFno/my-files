import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ws_service.dart';

/// First screen: enter the host address and display name, then connect.
///
/// Only the host address and display name are persisted (shared_preferences).
/// Messages and rooms are never stored on the device.
class ConnectScreen extends StatefulWidget {
  final WsService service;

  const ConnectScreen({super.key, required this.service});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  static const _hostKey = 'host';
  static const _nameKey = 'display_name';

  final _hostController = TextEditingController();
  final _nameController = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _hostController.text = prefs.getString(_hostKey) ?? 'ws://192.168.1.50:8080';
    _nameController.text = prefs.getString(_nameKey) ?? '';
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _hostController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  /// Accepts "192.168.1.50:8080" as well as full "ws://..." addresses.
  String _normalizeHost(String raw) {
    final value = raw.trim();
    if (value.startsWith('ws://') || value.startsWith('wss://')) return value;
    return 'ws://$value';
  }

  Future<void> _connect() async {
    final url = _normalizeHost(_hostController.text);
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => widget.service.lastError = 'نام نمایشی را وارد کنید');
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_hostKey, url);
    await prefs.setString(_nameKey, name);

    try {
      await widget.service.connect(url, name);
      // On success the root widget swaps to the rooms screen automatically.
    } catch (_) {
      // The reason is stored in service.lastError and shown below.
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('اتصال به سرور')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: !_loaded
                  ? const Center(child: CircularProgressIndicator())
                  : ValueListenableBuilder<ConnStatus>(
                      valueListenable: widget.service.status,
                      builder: (context, status, _) {
                        final connecting = status == ConnStatus.connecting;
                        final error = widget.service.lastError;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _hostController,
                              enabled: !connecting,
                              keyboardType: TextInputType.url,
                              textDirection: TextDirection.ltr,
                              decoration: const InputDecoration(
                                labelText: 'آدرس هاست',
                                hintText: 'ws://192.168.1.50:8080',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 16),
                            TextField(
                              controller: _nameController,
                              enabled: !connecting,
                              decoration: const InputDecoration(
                                labelText: 'نام نمایشی',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 24),
                            FilledButton.icon(
                              onPressed: connecting ? null : _connect,
                              icon: connecting
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.link),
                              label: Text(
                                connecting
                                    ? 'در حال اتصال...'
                                    : (error != null ? 'تلاش مجدد' : 'اتصال'),
                              ),
                            ),
                            if (error != null && !connecting) ...[
                              const SizedBox(height: 16),
                              Text(
                                error,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: theme.colorScheme.error),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
