import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

/// Fast, GPU-composited slide+fade transition (180ms) for snappy navigation on Android/iOS.
class _SnappyPageTransitionsBuilder extends PageTransitionsBuilder {
  const _SnappyPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0.06, 0),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(opacity: curved, child: child),
    );
  }
}

/// Light theme for information-dense management screens; dark theme is available
/// system-wide and is also used for branded surfaces (splash, auth header, member hero).
class AppTheme {
  const AppTheme._();

  static ThemeData? _light;
  static ThemeData? _dark;

  // Cached so rebuilding MaterialApp never re-constructs GoogleFonts text themes.
  static ThemeData light() => _light ??= _build(Brightness.light);
  static ThemeData dark() => _dark ??= _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final isDark = b == Brightness.dark;
    final bg = isDark ? FnColors.ink : FnColors.paper;
    final surface = isDark ? FnColors.charcoal : FnColors.white;
    final onSurface = isDark ? FnColors.white : FnColors.ink;
    final outline = isDark ? FnColors.charcoal600 : FnColors.line;

    final scheme = ColorScheme(
      brightness: b,
      primary: isDark ? FnColors.lime : FnColors.ink,
      onPrimary: isDark ? FnColors.ink : FnColors.white,
      secondary: FnColors.lime,
      onSecondary: FnColors.ink,
      error: FnColors.danger,
      onError: FnColors.white,
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: FnColors.muted,
      outline: outline,
      outlineVariant: outline,
      surfaceContainerHighest: isDark ? FnColors.charcoal700 : FnColors.paper,
    );

    final base = GoogleFonts.interTextTheme(ThemeData(brightness: b).textTheme);
    final display = GoogleFonts.spaceGrotesk();
    final text = base.copyWith(
      headlineMedium: display.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: onSurface,
          letterSpacing: -0.3),
      headlineSmall: display.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: onSurface,
          letterSpacing: -0.2),
      titleLarge: display.copyWith(
          fontSize: 18, fontWeight: FontWeight.w600, color: onSurface),
      titleMedium: base.titleMedium?.copyWith(
          fontSize: 15, fontWeight: FontWeight.w600, color: onSurface),
      titleSmall: base.titleSmall?.copyWith(
          fontSize: 13, fontWeight: FontWeight.w600, color: onSurface),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: 15, color: onSurface),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 14, color: onSurface),
      bodySmall: base.bodySmall?.copyWith(fontSize: 12, color: FnColors.muted),
      labelLarge:
          base.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      labelSmall: base.labelSmall?.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.0,
          color: FnColors.muted),
    );

    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FnRadius.sm));
    OutlineInputBorder border(Color c) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(FnRadius.sm),
        borderSide: BorderSide(color: c));

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      textTheme: text,
      dividerColor: outline,
      dividerTheme: DividerThemeData(color: outline, space: 1, thickness: 1),
      // Snappy GPU-composited transitions instead of heavy default M3 zoom.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: _SnappyPageTransitionsBuilder(),
          TargetPlatform.iOS: _SnappyPageTransitionsBuilder(),
          TargetPlatform.macOS: _SnappyPageTransitionsBuilder(),
          TargetPlatform.windows: _SnappyPageTransitionsBuilder(),
          TargetPlatform.linux: _SnappyPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        shadowColor: const Color(0x22000000),
        centerTitle: false,
        titleTextStyle: text.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: FnRadius.card,
            side: BorderSide(color: isDark ? outline : FnColors.cardLine)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: FnColors.ink,
        foregroundColor: FnColors.lime,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            minimumSize: const Size(64, 48),
            shape: shape,
            textStyle: text.labelLarge),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: shape,
          foregroundColor: onSurface,
          side: BorderSide(color: outline),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
              foregroundColor: onSurface, textStyle: text.labelLarge)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        border: border(isDark ? outline : FnColors.cardLine),
        enabledBorder: border(isDark ? outline : FnColors.cardLine),
        focusedBorder: border(onSurface),
        errorBorder: border(FnColors.danger),
        focusedErrorBorder: border(FnColors.danger),
        labelStyle: TextStyle(color: FnColors.muted, fontSize: 14),
        floatingLabelStyle: TextStyle(color: onSurface),
      ),
      // Dark bottom bar with a lime pill: the signature look across all roles.
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: FnColors.ink,
        indicatorColor: FnColors.lime,
        indicatorShape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontSize: 11,
              fontWeight: s.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: s.contains(WidgetState.selected)
                  ? FnColors.white
                  : const Color(0x99FFFFFF),
            )),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            size: 22,
            color: s.contains(WidgetState.selected)
                ? FnColors.ink
                : const Color(0x99FFFFFF))),
      ),
      chipTheme: ChipThemeData(
        shape: shape,
        side: BorderSide(color: outline),
        backgroundColor: surface,
        selectedColor: isDark ? FnColors.charcoal600 : FnColors.lime,
        labelStyle: text.bodySmall
            ?.copyWith(color: onSurface, fontWeight: FontWeight.w500),
        checkmarkColor: isDark ? FnColors.lime : FnColors.ink,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
            borderRadius:
                BorderRadius.vertical(top: Radius.circular(FnRadius.lg))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FnRadius.lg)),
      ),
      snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating, backgroundColor: FnColors.ink),
      listTileTheme: ListTileThemeData(
          iconColor: FnColors.muted,
          titleTextStyle:
              text.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
    );
  }
}
