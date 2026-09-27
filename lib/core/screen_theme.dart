import 'package:flutter/material.dart';
import 'app_colors.dart';

extension ScreenThemeX on BuildContext {
  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;

  Color get screenBackground =>
      isDarkMode ? AppColors.darkScaffoldBg : AppColors.lightScaffoldBg;

  Color get screenSurface =>
      isDarkMode ? AppColors.darkSurface : AppColors.lightSurface;

  Color get screenSurfaceAlt =>
      isDarkMode ? AppColors.darkSurfaceAlt : AppColors.lightSurfaceAlt;

  Color get screenBorder =>
      isDarkMode ? AppColors.darkBorder : AppColors.lightBorder;

  Color get textPrimary =>
      isDarkMode ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;

  Color get textSecondary =>
      isDarkMode ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;

  Color get textMuted =>
      isDarkMode ? AppColors.darkTextMuted : AppColors.lightTextMuted;

  Color soft(Color color, {double lightAlpha = .10, double darkAlpha = .18}) {
    return color.withValues(alpha: isDarkMode ? darkAlpha : lightAlpha);
  }

  List<BoxShadow> get screenShadow => isDarkMode
      ? [
          BoxShadow(
            color: AppColors.brandPrimary.withValues(alpha: .08),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ]
      : [
          BoxShadow(
            color: AppColors.black.withValues(alpha: .06),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ];
}
