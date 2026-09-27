import 'package:flutter/material.dart';

import '../services/storage_service.dart';

/// A language the app can run in.
///
/// [nativeName] is what the option is labelled with — people recognise their
/// own language in its own script far faster than in English — and
/// [englishName] is the supporting line beneath it.
class AppLanguage {
  final String code;
  final String nativeName;
  final String englishName;

  const AppLanguage({
    required this.code,
    required this.nativeName,
    required this.englishName,
  });

  Locale get locale => Locale(code);

  static const english = AppLanguage(
    code: 'en',
    nativeName: 'English',
    englishName: 'English',
  );
  static const telugu = AppLanguage(
    code: 'te',
    nativeName: 'తెలుగు',
    englishName: 'Telugu',
  );
  static const hindi = AppLanguage(
    code: 'hi',
    nativeName: 'हिंदी',
    englishName: 'Hindi',
  );

  static const all = [english, telugu, hindi];

  /// The language for [code], falling back to English for anything we do not
  /// offer — including a null code, which is what a first launch looks like.
  static AppLanguage fromCode(String? code) {
    if (code == null || code.isEmpty) return english;
    for (final language in all) {
      if (language.code == code) return language;
    }
    return english;
  }

  static List<Locale> get supportedLocales =>
      all.map((l) => l.locale).toList(growable: false);
}

/// Holds the app's current language, mirroring [ThemeNotifier]'s shape.
class LanguageNotifier extends ChangeNotifier {
  AppLanguage _language;

  LanguageNotifier(this._language);

  AppLanguage get language => _language;

  Locale get locale => _language.locale;

  Future<void> setLanguage(AppLanguage language) async {
    // Persist regardless: re-picking the language already in use is how a
    // first-launch user confirms English, and that choice has to stick or the
    // language screen shows again next launch.
    final changed = language.code != _language.code;
    _language = language;
    if (changed) notifyListeners();
    await StorageService.saveLanguage(language.code);
  }
}
