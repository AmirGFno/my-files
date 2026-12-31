import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../theme/palette.dart';

/// Screen background. The clean theme is a plain color. The hacker theme
/// adds a grid, a moving scan line and scan lines, drawn with a CustomPainter.
class AppBackground extends StatefulWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  State<AppBackground> createState() => _AppBackgroundState();
}

class _AppBackgroundState extends State<AppBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _scan = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat();

  @override
  void dispose() {
    _scan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    if (!app.isHacker) {
      return ColoredBox(color: p.bg, child: widget.child);
    }
    return Stack(
      children: [
        Positioned.fill(child: ColoredBox(color: p.bg)),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(painter: _HackerPainter(p, _scan)),
            ),
          ),
        ),
        Positioned.fill(child: widget.child),
      ],
    );
  }
}

class _HackerPainter extends CustomPainter {
  _HackerPainter(this.palette, this.animation) : super(repaint: animation);

  final Palette palette;
  final Animation<double> animation;

  static const _step = 36.0;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = palette.accent.withValues(alpha: 0.07)
      ..strokeWidth = 1;
    for (double x = 0; x <= size.width; x += _step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y <= size.height; y += _step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    // A soft band that sweeps from top to bottom.
    final bandTop = size.height * animation.value - 40;
    final band = Rect.fromLTWH(0, bandTop, size.width, 80);
    final bandPaint = Paint()
      ..shader = LinearGradient(
        colors: [
          palette.accent.withValues(alpha: 0),
          palette.accent.withValues(alpha: 0.16),
          palette.accent.withValues(alpha: 0),
        ],
      ).createShader(band);
    canvas.drawRect(band, bandPaint);

    // Fine scan lines over everything.
    final lines = Paint()..color = Colors.black.withValues(alpha: 0.18);
    for (double y = 0; y < size.height; y += 4) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), lines);
    }
  }

  @override
  bool shouldRepaint(covariant _HackerPainter oldDelegate) => oldDelegate.palette != palette;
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
        boxShadow: p.dark ? [BoxShadow(color: p.glow, blurRadius: 18)] : const [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 4))],
      ),
      child: child,
    );
  }
}
