import 'package:flutter/material.dart';
import '../services/storage_service.dart';

class ThemeNotifier extends ChangeNotifier {
  late ThemeMode _themeMode;

  ThemeNotifier(ThemeMode initialThemeMode) {
    _themeMode = initialThemeMode;
  }

  ThemeMode get themeMode => _themeMode;

  bool get isDark => _themeMode == ThemeMode.dark;

  Future<void> setDarkMode(bool enabled) async {
    _themeMode = enabled ? ThemeMode.dark : ThemeMode.light;
    notifyListeners();
    await StorageService.saveDarkMode(enabled);
  }
}
