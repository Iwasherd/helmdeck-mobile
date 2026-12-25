import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// One accent for actions, `tertiary` for success, neutral surfaces for the rest.
ColorScheme deckColors(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(
    seedColor: const Color(0xff2f62d9),
    brightness: brightness,
  );
  return dark
      ? base.copyWith(
          primary: const Color(0xff8fb8ff),
          onPrimary: const Color(0xff0e0f12),
          primaryContainer: const Color(0xff243047),
          secondaryContainer: const Color(0xff262930),
          onSecondaryContainer: const Color(0xffeceef2),
          onPrimaryContainer: const Color(0xffeceef2),
          tertiary: const Color(0xff5fd0a0),
          onTertiary: const Color(0xff0e0f12),
          error: const Color(0xffff7f76),
          surface: const Color(0xff0e0f12),
          onSurface: const Color(0xffeceef2),
          onSurfaceVariant: const Color(0xff989ea8),
          surfaceContainerLowest: const Color(0xff0a0b0d),
          surfaceContainerLow: const Color(0xff17191d),
          surfaceContainer: const Color(0xff1b1d22),
          surfaceContainerHigh: const Color(0xff1f2127),
          surfaceContainerHighest: const Color(0xff262930),
          outline: const Color(0xff4a4f59),
          outlineVariant: const Color(0xff2b2e35),
        )
      : base.copyWith(
          primary: const Color(0xff2f62d9),
          onPrimary: Colors.white,
          primaryContainer: const Color(0xffdfe8ff),
          secondaryContainer: const Color(0xffe5e8ed),
          onSecondaryContainer: const Color(0xff15171c),
          onPrimaryContainer: const Color(0xff15171c),
          tertiary: const Color(0xff188a5c),
          onTertiary: Colors.white,
          error: const Color(0xffcf3a30),
          surface: const Color(0xfff4f5f7),
          onSurface: const Color(0xff15171c),
          onSurfaceVariant: const Color(0xff636a76),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: Colors.white,
          surfaceContainer: Colors.white,
          surfaceContainerHigh: const Color(0xffeceef2),
          surfaceContainerHighest: const Color(0xffe5e8ed),
          outline: const Color(0xffb4b9c2),
          outlineVariant: const Color(0xffdcdfe5),
        );
}

ThemeData deckTheme(Brightness brightness) {
  final colors = deckColors(brightness);
  final base = ThemeData(
    brightness: brightness,
    colorScheme: colors,
    platform: TargetPlatform.iOS,
  ).textTheme;
  // Material spacing makes text look loose; these are the values iOS itself
  // uses for its system font at each size.
  final tracking = <double, double>{
    12.0: 0.0,
    13.0: -0.08,
    15.0: -0.23,
    16.0: -0.31,
    17.0: -0.43,
    20.0: -0.45,
    22.0: -0.26,
  };
  TextStyle? style(TextStyle? value, double size, FontWeight weight) =>
      value?.copyWith(
        fontSize: size,
        height: 1.35,
        letterSpacing: tracking[size],
        fontWeight: weight,
        color: colors.onSurface,
      );
  final text = base.copyWith(
    headlineSmall: style(base.headlineSmall, 22, FontWeight.w700),
    titleLarge: style(base.titleLarge, 20, FontWeight.w700),
    titleMedium: style(base.titleMedium, 17, FontWeight.w600),
    titleSmall: style(base.titleSmall, 15, FontWeight.w600),
    bodyLarge: style(base.bodyLarge, 16, FontWeight.w400),
    bodyMedium: style(base.bodyMedium, 15, FontWeight.w400),
    bodySmall: style(base.bodySmall, 13, FontWeight.w400),
    labelLarge: style(base.labelLarge, 15, FontWeight.w600),
    labelMedium: style(base.labelMedium, 13, FontWeight.w500),
    labelSmall: style(base.labelSmall, 12, FontWeight.w500),
  );
  OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: color, width: width),
  );
  return ThemeData(
    brightness: brightness,
    colorScheme: colors,
    platform: TargetPlatform.iOS,
    textTheme: text,
    scaffoldBackgroundColor: colors.surface,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: brightness,
      primaryColor: colors.primary,
      scaffoldBackgroundColor: colors.surface,
      barBackgroundColor: colors.surfaceContainer,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 54,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      titleTextStyle: text.titleLarge,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainerHigh,
      border: border(Colors.transparent, 0),
      enabledBorder: border(Colors.transparent, 0),
      focusedBorder: border(colors.primary, 1.5),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: colors.outline,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dividerTheme: DividerThemeData(color: colors.outlineVariant, thickness: 1),
  );
}
