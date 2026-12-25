import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jhentai/src/config/theme_config.dart';

void main() {
  test('Windows palettes persist, support both modes and readable foregrounds',
      () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      expect(DesktopSurface.parse(null), DesktopSurface.neutral);
      expect(DesktopSurface.parse('invalid'), DesktopSurface.neutral);
      for (final p in DesktopSurface.values) {
        expect(DesktopSurface.parse(p.name), p);
        for (final b in Brightness.values) {
          final t = ThemeConfig.theme(Colors.blue, b, surface: p);
          final c = t.colorScheme;
          expect(t.scaffoldBackgroundColor,
              Color(b == Brightness.dark ? p.dark : p.light));
          expect(t.appBarTheme.backgroundColor, c.surface);
          for (final bg in [c.surface, c.surfaceContainerHighest]) {
            final ratio = (c.onSurface.computeLuminance() + .05) /
                (bg.computeLuminance() + .05);
            expect(ratio > 1 ? ratio : 1 / ratio, greaterThan(4.5));
          }
        }
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
