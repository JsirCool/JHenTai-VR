import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

enum DesktopSurface {
  neutral('中性灰', 'Neutral', 0xFF131313, 0xFFFAFAFA),
  forest('深森林绿', 'Forest', 0xFF102A22, 0xFFE8F3EC),
  navy('深海蓝', 'Midnight blue', 0xFF10233D, 0xFFE8F0FA),
  teal('深青色', 'Teal', 0xFF0D2C31, 0xFFE4F3F4),
  plum('暮紫色', 'Plum', 0xFF2C2038, 0xFFF3ECF8),
  slate('蓝灰色', 'Slate', 0xFF222C37, 0xFFEDF0F4);

  final String zh, en;
  final int dark, light;
  const DesktopSurface(this.zh, this.en, this.dark, this.light);
  static DesktopSurface parse(Object? value) =>
      values.firstWhere((p) => p.name == value, orElse: () => neutral);
}

class ThemeConfig {
  /// Since Flutter 3.35, Material buttons default to the basic arrow cursor on desktop; restore the hand cursor.
  static const WidgetStatePropertyAll<MouseCursor> clickableMouseCursor =
      WidgetStatePropertyAll(WidgetStateMouseCursor.clickable);

  static ThemeData theme(Color color, Brightness brightness,
      {DesktopSurface surface = DesktopSurface.neutral}) {
    ThemeData themeData = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorSchemeSeed: color,

      /// default w500 is not supported for chinese characters in some devices
      textTheme:
          const TextTheme(titleMedium: TextStyle(fontWeight: FontWeight.w400)),
      appBarTheme: const AppBarTheme(scrolledUnderElevation: 0),
      navigationBarTheme: const NavigationBarThemeData(
        height: 48,
        surfaceTintColor: Colors.transparent,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
      ),
      popupMenuTheme:
          const PopupMenuThemeData(surfaceTintColor: Colors.transparent),
      textButtonTheme: const TextButtonThemeData(
          style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      elevatedButtonTheme: const ElevatedButtonThemeData(
          style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      outlinedButtonTheme: const OutlinedButtonThemeData(
          style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      iconButtonTheme: const IconButtonThemeData(
          style: ButtonStyle(mouseCursor: clickableMouseCursor)),
      listTileTheme: const ListTileThemeData(mouseCursor: clickableMouseCursor),
      switchTheme: const SwitchThemeData(mouseCursor: clickableMouseCursor),
      checkboxTheme: const CheckboxThemeData(mouseCursor: clickableMouseCursor),
      radioTheme: const RadioThemeData(mouseCursor: clickableMouseCursor),
      sliderTheme: const SliderThemeData(mouseCursor: clickableMouseCursor),
      tabBarTheme: const TabBarThemeData(mouseCursor: clickableMouseCursor),
    );

    // Keep desktop surfaces neutral, independent of the accent seed.
    if (defaultTargetPlatform == TargetPlatform.windows) {
      final dark = brightness == Brightness.dark;
      final base = Color(dark ? surface.dark : surface.light);
      Color tone(int channel) {
        int shift(int c) => (c + channel - (dark ? 19 : 250)).clamp(0, 255);
        final rgb = base.toARGB32();
        return Color.fromARGB(255, shift((rgb >> 16) & 255),
            shift((rgb >> 8) & 255), shift(rgb & 255));
      }

      final colors = themeData.colorScheme.copyWith(
        surface: base,
        surfaceBright: tone(dark ? 55 : 250),
        surfaceDim: tone(dark ? 19 : 220),
        surfaceContainerLowest: tone(dark ? 13 : 255),
        surfaceContainerLow: tone(dark ? 27 : 247),
        surfaceContainer: tone(dark ? 32 : 242),
        surfaceContainerHigh: tone(dark ? 39 : 237),
        surfaceContainerHighest: tone(dark ? 47 : 232),
        surfaceTint: Colors.transparent,
      );
      themeData = themeData.copyWith(
          colorScheme: colors,
          scaffoldBackgroundColor: colors.surface,
          canvasColor: colors.surface);
    }
    return themeData.copyWith(
      appBarTheme: themeData.appBarTheme
          .copyWith(backgroundColor: themeData.colorScheme.surface),
      dialogTheme:
          DialogThemeData(backgroundColor: themeData.colorScheme.surface),
    );
  }
}
