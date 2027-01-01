import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// A surface filled with [color]. On a palette with blur (the glass theme) the
/// content behind it is blurred with a real BackdropFilter, and the fill is
/// translucent. Other palettes paint a solid fill with no blur.
class GlassFill extends StatelessWidget {
  const GlassFill({
    super.key,
    required this.palette,
    required this.color,
    required this.child,
    this.borderRadius = BorderRadius.zero,
    this.border,
    this.padding,
    this.shadows,
  });

  final Palette palette;
  final Color color;
  final Widget child;
  final BorderRadiusGeometry borderRadius;
  final BoxBorder? border;
  final EdgeInsetsGeometry? padding;

  /// Shadows for solid surfaces. Not used on blurred ones (the clip would cut them).
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final blurred = palette.blur > 0;
    final box = BoxDecoration(
      color: color,
      borderRadius: borderRadius,
      border: border,
      boxShadow: blurred ? null : shadows,
    );
    final content = Container(padding: padding, decoration: box, child: child);
    if (!blurred) return content;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: palette.blur, sigmaY: palette.blur),
        child: content,
      ),
    );
  }
}
