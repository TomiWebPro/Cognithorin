import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'strings_de.dart';
import 'strings_ja.dart';
import 'strings_zh.dart';

/// The languages the app can be shown in.
enum AppLanguage {
  english('en', 'English', {}),
  chinese('zh', '简体中文', stringsZh),
  german('de', 'Deutsch', stringsDe),
  japanese('ja', '日本語', stringsJa);

  const AppLanguage(this.code, this.nativeName, this.translations);

  /// The ISO 639 code, which is also the name stored on the device.
  final String code;

  /// The language's own name, never translated.
  final String nativeName;

  /// English text to this language's text.
  final Map<String, String> translations;

  Locale get locale => Locale(code);

  static AppLanguage? fromCode(Object? code) {
    for (final language in values) {
      if (language.code == code) return language;
    }
    return null;
  }
}

/// The language chosen on this device. Until the user picks one, the app
/// follows the system and falls back to English.
class AppLanguageChoice extends ChangeNotifier {
  AppLanguageChoice._();

  static final AppLanguageChoice instance = AppLanguageChoice._();

  static const String prefKey = 'app_language';
  static const String _system = 'system';

  AppLanguage? _chosen;
  List<Locale> _systemLocales = const [];
  bool _changedByUser = false;

  /// The user's choice, or null while the app follows the system.
  AppLanguage? get chosen => _chosen;

  /// The language to show.
  AppLanguage get current => _chosen ?? _fromSystem;

  AppLanguage get _fromSystem {
    for (final locale in _systemLocales) {
      final language = AppLanguage.fromCode(locale.languageCode);
      if (language != null) return language;
    }
    return AppLanguage.english;
  }

  /// Takes over the system's languages, in the user's order of preference.
  void useSystemLocales(List<Locale> locales) {
    final before = current;
    _systemLocales = locales;
    if (current != before) notifyListeners();
  }

  /// Restores the saved choice. A storage failure leaves the system language.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // A slow read must not undo a tap that happened in the meantime.
      if (!_changedByUser) _set(AppLanguage.fromCode(prefs.get(prefKey)));
    } catch (_) {}
  }

  /// Applies [language] immediately, then remembers it for the next start.
  /// Null follows the system.
  Future<void> choose(AppLanguage? language) async {
    _changedByUser = true;
    _set(language);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, language?.code ?? _system);
    } catch (_) {
      // The choice still holds for this session.
    }
  }

  void _set(AppLanguage? language) {
    if (language == _chosen) return;
    _chosen = language;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _changedByUser = false;
    _systemLocales = const [];
    _set(null);
  }
}
