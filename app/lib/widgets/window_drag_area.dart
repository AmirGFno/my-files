import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// On Windows the app draws its own title bar (see main.dart). Dragging the
/// header moves the window, and a double click maximizes or restores it.
/// Elsewhere (Android) it does nothing.
class WindowDragArea extends StatelessWidget {
  const WindowDragArea({super.key, required this.child});

  final Widget child;

  static bool get enabled => Platform.isWindows;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onDoubleTap: toggleMaximize,
      child: DragToMoveArea(child: child),
    );
  }
}

/// Maximizes the window, or restores it when it is already maximized.
Future<void> toggleMaximize() async {
  if (await windowManager.isMaximized()) {
    await windowManager.unmaximize();
  } else {
    await windowManager.maximize();
  }
}
