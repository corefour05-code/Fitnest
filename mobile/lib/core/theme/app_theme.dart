import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

/// Light theme for information-dense management screens; dark theme is available
/// system-wide and is also used for branded surfaces (splash, auth header, member hero).
class AppTheme {
  const AppTheme._();

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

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
      headlineMedium: display.copyWith(fontSize: 24, fontWeight: FontWeight.w600, color: onSurface, letterSpacing: -0.3),
      headlineSmall: display.copyWith(fontSize: 20, fontWeight: FontWeight.w600, color: onSurface, letterSpacing: -0.2),
      titleLarge: display.copyWith(fontSize: 18, fontWeight: FontWeight.w600, color: onSurface),
      titleMedium: base.titleMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: onSurface),
      titleSmall: base.titleSmall?.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: onSurface),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: 15, color: onSurface),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 14, color: onSurface),
      bodySmall: base.bodySmall?.copyWith(fontSize: 12, color: FnColors.muted),
      labelLarge: base.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      labelSmall: base.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 1.0, color: FnColors.muted),
    );

    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(FnRadius.sm));
    OutlineInputBorder border(Color c) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(FnRadius.sm), borderSide: BorderSide(color: c));

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      textTheme: text,
      dividerColor: outline,
      dividerTheme: DividerThemeData(color: outline, space: 1, thickness: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        shape: Border(bottom: BorderSide(color: outline)),
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: FnRadius.card, side: BorderSide(color: outline)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(64, 48), shape: shape, textStyle: text.labelLarge),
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
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: onSurface, textStyle: text.labelLarge)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        border: border(outline),
        enabledBorder: border(outline),
        focusedBorder: border(onSurface),
        errorBorder: border(FnColors.danger),
        focusedErrorBorder: border(FnColors.danger),
        labelStyle: TextStyle(color: FnColors.muted, fontSize: 14),
        floatingLabelStyle: TextStyle(color: onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: isDark ? FnColors.charcoal600 : FnColors.lime50,
        elevation: 0,
        height: 64,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontSize: 11,
              fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
              color: s.contains(WidgetState.selected) ? onSurface : FnColors.muted,
            )),
        iconTheme: WidgetStateProperty.resolveWith(
            (s) => IconThemeData(size: 22, color: s.contains(WidgetState.selected) ? onSurface : FnColors.muted)),
      ),
      chipTheme: ChipThemeData(
        shape: shape,
        side: BorderSide(color: outline),
        backgroundColor: surface,
        selectedColor: isDark ? FnColors.charcoal600 : FnColors.lime,
        labelStyle: text.bodySmall?.copyWith(color: onSurface, fontWeight: FontWeight.w500),
        checkmarkColor: isDark ? FnColors.lime : FnColors.ink,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(FnRadius.lg))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(FnRadius.lg)),
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: FnColors.ink),
      listTileTheme: ListTileThemeData(iconColor: FnColors.muted, titleTextStyle: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
    );
  }
}
