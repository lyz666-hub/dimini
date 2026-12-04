import 'package:material_ui/material_ui.dart';

class DiminiColors {
  static const green = Color(0xFF067945);
  static const greenLight = Color(0xFF4CC38A);
  static const dark = Color(0xFF333333);
}

final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);

ThemeData buildDiminiTheme(Brightness brightness, {double fontScale = 1.0}) {
  final isDark = brightness == Brightness.dark;
  final surface = isDark ? const Color(0xFF121212) : const Color(0xFFFFFFFF);
  final gray = isDark ? const Color(0xFF2C2C2C) : const Color(0xFFC4C4C4);
  final fg = isDark ? Colors.white : Colors.black87;
  final fgMuted = isDark ? Colors.white60 : Colors.black54;

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: surface,
    colorScheme: ColorScheme.fromSeed(seedColor: DiminiColors.green, brightness: brightness, surface: surface),
    splashFactory: InkSparkle.splashFactory,
  );
  final textTheme = _scaleSpacing(base.textTheme.apply(bodyColor: fg, displayColor: fg), fontScale);
  return base.copyWith(
    textTheme: textTheme,
    cardTheme: CardThemeData(
      color: gray.withValues(alpha: 0.7),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(41)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: DiminiColors.greenLight,
      inactiveTrackColor: gray,
      thumbColor: isDark ? Colors.white : DiminiColors.green,
      trackHeight: 4,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStatePropertyAll(isDark ? Colors.white : Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? DiminiColors.green : Colors.white),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected)
          ? null
          : (isDark ? Colors.white38 : Colors.black26)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: gray.withValues(alpha: 0.7),
      selectedColor: DiminiColors.green,
      labelStyle: TextStyle(color: fg),
      secondaryLabelStyle: const TextStyle(color: Colors.white),
      side: BorderSide.none,
    ),
    listTileTheme: ListTileThemeData(textColor: fg, iconColor: fgMuted),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: DiminiColors.green,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}

/// 字体放大时，字间距和行距按比例一起放大，看着更舒展
TextTheme _scaleSpacing(TextTheme t, double fontScale) {
  if (fontScale == 1.0) return t;
  TextStyle? adjust(TextStyle? s) {
    if (s == null) return null;
    final extra = (fontScale - 1).clamp(0.0, 1.0);
    final size = s.fontSize ?? 14;
    return s.copyWith(
      letterSpacing: (s.letterSpacing ?? 0) + size * 0.06 * extra,
      height: (s.height ?? 1.2) * (1 + 0.35 * extra),
    );
  }

  return t.copyWith(
    displayLarge: adjust(t.displayLarge),
    displayMedium: adjust(t.displayMedium),
    displaySmall: adjust(t.displaySmall),
    headlineLarge: adjust(t.headlineLarge),
    headlineMedium: adjust(t.headlineMedium),
    headlineSmall: adjust(t.headlineSmall),
    titleLarge: adjust(t.titleLarge),
    titleMedium: adjust(t.titleMedium),
    titleSmall: adjust(t.titleSmall),
    bodyLarge: adjust(t.bodyLarge),
    bodyMedium: adjust(t.bodyMedium),
    bodySmall: adjust(t.bodySmall),
    labelLarge: adjust(t.labelLarge),
    labelMedium: adjust(t.labelMedium),
    labelSmall: adjust(t.labelSmall),
  );
}
