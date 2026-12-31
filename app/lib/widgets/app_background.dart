import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import 'chat_backgrounds.dart';

/// Screen background for lists, settings and connecting screens. It uses the
/// same background the user picked for chats (ChatBackground), so every screen
/// matches the theme and the chosen style.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ChatBackground(id: app.chatBackground, palette: app.palette, child: child);
  }
}

/// Rounded panel used for forms and cards.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(20)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.border),
        boxShadow: p.dark ? [BoxShadow(color: p.glow, blurRadius: 18)] : [BoxShadow(color: p.glow.withValues(alpha: 0.08), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: child,
    );
  }
}
