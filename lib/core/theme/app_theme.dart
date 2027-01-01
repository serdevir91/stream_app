import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Fixed colors. Screens that follow the theme use `context.cs` and friends;
/// these are for posters, the player and other always-dark surfaces.
class AppColors {
  AppColors._();

  static const Color amber = Color(0xFFFFBE5C);
  static const Color ember = Color(0xFFFF8A4C);
  static const Color coral = Color(0xFFFF6248);

  /// Text and icons on top of the three above.
  static const Color onEmber = Color(0xFF1C0D04);

  static const Color good = Color(0xFF4ADE95);
  static const Color danger = Color(0xFFFF6B6B);
  static const Color star = Color(0xFFFFC94D);

  static const Color ink = Color(0xFF0B0D12);
  static const Color ink1 = Color(0xFF12151D);
  static const Color ink2 = Color(0xFF191D27);
  static const Color ink3 = Color(0xFF222734);

  /// The logo's gradient, for the mark and the main play button.
  static const LinearGradient flame = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [amber, coral],
  );
}

/// Colors, shapes and motion shared by every screen. Three modes: light,
/// dark and pure black (AMOLED).
class AppTheme {
  AppTheme._();

  static const String font = 'Figtree';
  static const double radius = 16;

  static ThemeData forMode(String mode) {
    switch (mode) {
      case 'light':
        const ember = Color(0xFFC2410C);
        return _build(
          ColorScheme.fromSeed(seedColor: ember, brightness: Brightness.light)
              .copyWith(
            primary: ember,
            onPrimary: Colors.white,
            surface: const Color(0xFFF7F6F4),
            onSurface: const Color(0xFF14161C),
            onSurfaceVariant: const Color(0xFF5B606D),
            outlineVariant: const Color(0xFFDDDAD5),
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: Colors.white,
            surfaceContainer: Colors.white,
            surfaceContainerHigh: const Color(0xFFEFEDEA),
            surfaceContainerHighest: const Color(0xFFE7E4E0),
          ),
          scaffold: const Color(0xFFF7F6F4),
        );
      case 'amoled':
        return _build(
          _dark.copyWith(
            surface: Colors.black,
            surfaceContainerLowest: Colors.black,
            surfaceContainerLow: const Color(0xFF0A0B0F),
            surfaceContainer: const Color(0xFF101218),
            surfaceContainerHigh: const Color(0xFF171A22),
            surfaceContainerHighest: const Color(0xFF1F232D),
          ),
          scaffold: Colors.black,
        );
      default:
        return _build(_dark, scaffold: AppColors.ink);
    }
  }

  static final ColorScheme _dark = ColorScheme.fromSeed(
    seedColor: AppColors.ember,
    brightness: Brightness.dark,
  ).copyWith(
    primary: AppColors.ember,
    onPrimary: AppColors.onEmber,
    surface: AppColors.ink,
    onSurface: const Color(0xFFF3F4F7),
    onSurfaceVariant: const Color(0xFF9CA4B5),
    outlineVariant: const Color(0xFF2E3442),
    surfaceContainerLowest: const Color(0xFF080A0E),
    surfaceContainerLow: AppColors.ink1,
    surfaceContainer: AppColors.ink2,
    surfaceContainerHigh: AppColors.ink3,
    surfaceContainerHighest: const Color(0xFF2B3140),
    secondaryContainer: const Color(0xFF3A2416),
    onSecondaryContainer: const Color(0xFFFFD9C2),
  );

  /// Status and navigation bar icons that contrast with the page.
  static SystemUiOverlayStyle overlayStyle(Brightness brightness) =>
      brightness == Brightness.light
          ? SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent)
          : SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent);

  static ThemeData _build(ColorScheme scheme, {required Color scaffold}) {
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: font,
      colorScheme: scheme,
      brightness: scheme.brightness,
      scaffoldBackgroundColor: scaffold,
      canvasColor: scaffold,
      visualDensity: VisualDensity.standard,
    );
    final plain = base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );
    // Material spaces small text for Roboto; Figtree is set tighter.
    final text = plain.copyWith(
      bodyLarge: plain.bodyLarge?.copyWith(letterSpacing: 0),
      bodyMedium: plain.bodyMedium?.copyWith(letterSpacing: 0),
      bodySmall: plain.bodySmall?.copyWith(letterSpacing: 0),
      titleSmall: plain.titleSmall?.copyWith(letterSpacing: 0),
      labelLarge: plain.labelLarge?.copyWith(letterSpacing: 0),
      labelMedium: plain.labelMedium?.copyWith(letterSpacing: 0),
      labelSmall: plain.labelSmall?.copyWith(letterSpacing: 0),
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    return base.copyWith(
      textTheme: text.copyWith(
        headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
        titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
        foregroundColor: scheme.onSurface,
        systemOverlayStyle: overlayStyle(scheme.brightness),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        indicatorColor: scheme.primary,
        labelColor: scheme.onSurface,
        unselectedLabelColor: scheme.onSurfaceVariant,
        dividerColor: Colors.transparent,
        labelStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w700, fontSize: 14),
        unselectedLabelStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w600, fontSize: 14),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
      ),
      listTileTheme: ListTileThemeData(
        shape: shape,
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.bodyLarge?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w600),
        subtitleTextStyle: text.bodyMedium?.copyWith(fontSize: 13, color: scheme.onSurfaceVariant, height: 1.3),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.brightness == Brightness.dark ? scheme.surfaceContainerHighest : null,
        contentTextStyle: scheme.brightness == Brightness.dark ? text.bodyMedium?.copyWith(color: scheme.onSurface) : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          minimumSize: const Size(0, 48),
          textStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w700, fontSize: 15),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(shape: const StadiumBorder(), elevation: 0),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const StadiumBorder(),
        side: BorderSide.none,
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.primary,
        checkmarkColor: scheme.onPrimary,
        showCheckmark: false,
        labelStyle: TextStyle(fontFamily: font, fontWeight: FontWeight.w600, fontSize: 13.5, color: scheme.onSurface),
        secondaryLabelStyle: TextStyle(fontFamily: font, fontWeight: FontWeight.w700, fontSize: 13.5, color: scheme.onPrimary),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radius),
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }
}
