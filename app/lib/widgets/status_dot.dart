import 'package:flutter/material.dart';

/// A small glowing dot that pulses. Used for connection and key status.
class StatusDot extends StatefulWidget {
  const StatusDot({super.key, required this.color});

  final Color color;

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final t = _pulse.value;
        return Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(color: widget.color.withValues(alpha: 0.3 + 0.5 * t), blurRadius: 4 + 8 * t, spreadRadius: 2 * t),
            ],
          ),
        );
      },
    );
  }
}
