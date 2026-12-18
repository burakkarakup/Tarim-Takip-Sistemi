import 'package:flutter/material.dart';

class AgroColors {
  AgroColors._();

  // Zemin ve yüzeyler
  static const Color background = Color(0xFFF5F6F2);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFF0F2EC);
  static const Color border = Color(0xFFE3E6DD);

  // Ana marka ve doğa tonları
  static const Color forest = Color(0xFF14281D);
  static const Color pine = Color(0xFF2D6A4F);
  static const Color sage = Color(0xFF52B788);
  static const Color sageSoft = Color(0xFFE8F3EC);

  // Su & sulama
  static const Color water = Color(0xFF0B6E99);
  static const Color waterSoft = Color(0xFFE6F4FA);

  // Durum renkleri
  static const Color amber = Color(0xFFD97706);
  static const Color amberSoft = Color(0xFFFEF3C7);
  static const Color coral = Color(0xFFDC2626);
  static const Color coralSoft = Color(0xFFFEE2E2);

  // Hava durumu kartı (sofistike arduvaz)
  static const Color slateDark = Color(0xFF16202A);
  static const Color slateLight = Color(0xFF243447);

  // Metinler
  static const Color textPrimary = Color(0xFF181D19);
  static const Color textSecondary = Color(0xFF5C645E);
  static const Color textMuted = Color(0xFF8C948E);
}

class AgroDecorations {
  AgroDecorations._();

  static BoxDecoration card({
    Color color = AgroColors.surface,
    Color borderColor = AgroColors.border,
    double borderWidth = 1,
    double radius = 20,
    bool elevated = true,
  }) {
    return BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor, width: borderWidth),
      boxShadow: elevated
          ? [
              BoxShadow(
                color: Colors.black.withOpacity(0.035),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ]
          : null,
    );
  }
}
