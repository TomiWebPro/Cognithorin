import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The looks a user can choose in Settings. What each one looks like lives in
/// `app_look_style.dart`; this file only names and stores the choice.
enum AppLook {
  standard('default'),
  appleDefault('apple_default'),
  defaultPremium('default_premium');

  const AppLook(this.id);

  /// The name stored on the device; do not change it once released.
  final String id;

  static AppLook fromId(Object? id) =>
      values.firstWhere((look) => look.id == id, orElse: () => standard);
}

/// The look chosen on this device; [AppLook.standard] until the user picks one.
///
/// The app root listens to it, so a change applies to the whole app at once.
/// Experimental mode covers the choice while it is on and does not change it.
class AppLookChoice extends ValueNotifier<AppLook> {
  AppLookChoice._() : super(AppLook.standard);

  static final AppLookChoice instance = AppLookChoice._();

  static const String prefKey = 'app_look';

  bool _changedByUser = false;

  /// Restores the saved choice. A storage failure leaves the standard look.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // A slow read must not undo a tap that happened in the meantime.
      if (!_changedByUser) value = AppLook.fromId(prefs.get(prefKey));
    } catch (_) {}
  }

  /// Applies [look] immediately, then remembers it for the next start.
  Future<void> choose(AppLook look) async {
    _changedByUser = true;
    value = look;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, look.id);
    } catch (_) {
      // The choice still holds for this session.
    }
  }

  @visibleForTesting
  void reset() {
    _changedByUser = false;
    value = AppLook.standard;
  }
}
