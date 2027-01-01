import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../i18n/strings.dart';
import '../theme/palette.dart';
import 'window_drag_area.dart';

/// Minimize, maximize/restore and close, drawn in the app header. Windows only:
/// on other platforms this is empty. Order follows the header (the end of the
/// header is on the right in LTR and on the left in RTL).
class WindowControls extends StatefulWidget {
  const WindowControls({super.key, required this.palette});

  final Palette palette;

  @override
  State<WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<WindowControls> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    if (!WindowDragArea.enabled) return;
    windowManager.addListener(this);
    windowManager.isMaximized().then((value) {
      if (mounted) setState(() => _maximized = value);
    });
  }

  @override
  void dispose() {
    if (WindowDragArea.enabled) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    if (!WindowDragArea.enabled) return const SizedBox.shrink();
    final p = widget.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _WindowButton(
          icon: Icons.minimize,
          tooltip: S.t('winMinimize'),
          palette: p,
          onTap: () => windowManager.minimize(),
        ),
        _WindowButton(
          icon: _maximized ? Icons.filter_none : Icons.crop_square,
          tooltip: S.t(_maximized ? 'winRestore' : 'winMaximize'),
          palette: p,
          onTap: toggleMaximize,
        ),
        _WindowButton(
          icon: Icons.close,
          tooltip: S.t('winClose'),
          palette: p,
          danger: true,
          onTap: () => windowManager.close(),
        ),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.icon,
    required this.tooltip,
    required this.palette,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final Palette palette;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    // Hover: accent glow in the theme colour; close turns the danger colour.
    final tint = widget.danger ? p.danger : p.accent;
    final iconColor = _hover && widget.danger ? Colors.white : p.text;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover ? tint.withValues(alpha: widget.danger ? 0.9 : 0.18) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              boxShadow: _hover
                  ? [BoxShadow(color: tint.withValues(alpha: 0.35), blurRadius: 10)]
                  : null,
            ),
            child: Icon(widget.icon, size: 16, color: iconColor),
          ),
        ),
      ),
    );
  }
}
