// The glass theme is a palette with blur and a gradient. Every other palette
// must stay solid, so existing themes look exactly as before.
import 'package:flutter_test/flutter_test.dart';
import 'package:local_chat/theme/palette.dart';

void main() {
  test('glass palette blurs and has a gradient background', () {
    final glass = Palette.of('glass');
    expect(identical(glass, Palette.glass), isTrue);
    expect(glass.blur, greaterThan(0));
    expect(glass.backgroundGradient, isNotNull);
    expect(glass.backgroundGradient!.length, greaterThanOrEqualTo(2));
  });

  test('other palettes stay solid with no gradient', () {
    for (final id in ['hacker', 'clean', 'bluepink', 'mono', 'normaldark', 'neonlight']) {
      final p = Palette.of(id);
      expect(p.blur, 0, reason: id);
      expect(p.backgroundGradient, isNull, reason: id);
    }
  });

  test('unknown theme id falls back to clean', () {
    expect(identical(Palette.of('no-such-theme'), Palette.clean), isTrue);
  });
}
