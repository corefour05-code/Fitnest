import 'package:flutter/material.dart';

/// Fitnest design tokens — mirrored in website/tailwind.config.ts.
class FnColors {
  const FnColors._();

  static const ink = Color(0xFF101315);
  static const charcoal = Color(0xFF15191C);
  static const charcoal700 = Color(0xFF1E2327);
  static const charcoal600 = Color(0xFF2A3035);
  static const lime = Color(0xFFC5F36A);
  static const lime600 = Color(0xFFADD94F);
  static const lime50 = Color(0xFFF4FCE3);
  static const paper = Color(0xFFF5F6F4);
  static const white = Color(0xFFFFFFFF);
  static const muted = Color(0xFF777F7A);
  static const line = Color(0xFFE5E8E3);
  static const success = Color(0xFF2F8A57);
  static const warning = Color(0xFFB7791F);
  static const danger = Color(0xFFC2413A);

  // Accents for module icons and charts
  static const blue = Color(0xFF3B6FF5);
  static const violet = Color(0xFF7C5CF0);
  static const orange = Color(0xFFF07B2E);
  static const teal = Color(0xFF14A38B);
  static const pink = Color(0xFFE0457B);
  static const cardLine = Color(0xFFECEEE9);

  /// Hero gradient used on dashboards and the member card.
  static const heroGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1B2124), Color(0xFF0E1112)],
  );
}

/// Soft elevation used for floating surfaces.
class FnShadow {
  const FnShadow._();

  static const soft = [
    BoxShadow(color: Color(0x0F101315), blurRadius: 18, offset: Offset(0, 6))
  ];
}

class FnSpace {
  const FnSpace._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

class FnRadius {
  const FnRadius._();

  static const double sm = 10;
  static const double md = 16;
  static const double lg = 22;
  static final BorderRadius card = BorderRadius.circular(md);
}
