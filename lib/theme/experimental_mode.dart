import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-local switch for unfinished looks and features. Off by default.
///
/// It shows either the 1999 look (`theme_1999.dart`) or the Orbit view
/// (`orbit/orbit_screen.dart`), as chosen in `OrbitChoices`.
/// The app root listens to it, so a change applies to the whole app at once.
class ExperimentalMode extends ValueNotifier<bool> {
  ExperimentalMode._() : super(false);

  static final ExperimentalMode instance = ExperimentalMode._();

  static const String prefKey = 'experimental_mode';

  bool _changedByUser = false;

  /// Restores the saved choice. A storage failure leaves the default look.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // A slow read must not undo a tap that happened in the meantime.
      if (!_changedByUser) value = prefs.getBool(prefKey) ?? false;
    } catch (_) {}
  }

  /// Applies [enabled] immediately, then remembers it for the next start.
  Future<void> setEnabled(bool enabled) async {
    _changedByUser = true;
    value = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, enabled);
    } catch (_) {
      // The choice still holds for this session.
    }
  }

  @visibleForTesting
  void reset() {
    _changedByUser = false;
    value = false;
  }
}
