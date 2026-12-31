import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_controller.dart';
import '../i18n/strings.dart';

/// Shows this Windows machine's address for other devices, with a copy button.
class LocalAddressCard extends StatefulWidget {
  const LocalAddressCard({super.key, required this.address});

  final String address;

  @override
  State<LocalAddressCard> createState() => _LocalAddressCardState();
}

class _LocalAddressCardState extends State<LocalAddressCard> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.address));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(S.t('localAddressTitle'), style: TextStyle(color: p.textMuted, fontSize: 12)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  widget.address,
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
        ],
      ),
    );
  }
}
