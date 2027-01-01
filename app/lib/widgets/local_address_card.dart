import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';
import 'glass.dart';

/// Shows this device's addresses for other devices, each with a copy button:
/// the app address (ws://) and, when the host serves it, the browser guest
/// address (http://) for a phone or laptop without the app.
class LocalAddressCard extends StatelessWidget {
  const LocalAddressCard({super.key, required this.address, this.webAddress});

  final String address;
  final String? webAddress;

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return GlassFill(
      palette: p,
      color: p.card,
      padding: const EdgeInsets.all(12),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: p.border),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AddressRow(title: S.t('localAddressTitle'), value: address),
          if (webAddress != null) ...[
            const SizedBox(height: 10),
            _AddressRow(title: S.t('webGuestAddressTitle'), value: webAddress!, hint: S.t('webGuestHint')),
          ],
        ],
      ),
    );
  }
}

class _AddressRow extends StatefulWidget {
  const _AddressRow({required this.title, required this.value, this.hint});

  final String title;
  final String value;
  final String? hint;

  @override
  State<_AddressRow> createState() => _AddressRowState();
}

class _AddressRowState extends State<_AddressRow> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.value));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: TextStyle(color: p.textMuted, fontSize: 12)),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                widget.value,
                textDirection: TextDirection.ltr,
                style: TextStyle(color: p.accent, fontWeight: FontWeight.bold),
              ),
            ),
            TextButton.icon(
              onPressed: _copy,
              icon: Icon(_copied ? Icons.check : Icons.copy, size: 16),
              label: Text(_copied ? S.t('copied') : S.t('copy')),
            ),
          ],
        ),
        if (widget.hint != null) ...[
          const SizedBox(height: 4),
          Text(widget.hint!, style: TextStyle(color: p.textMuted, fontSize: 12)),
        ],
      ],
    );
  }
}
