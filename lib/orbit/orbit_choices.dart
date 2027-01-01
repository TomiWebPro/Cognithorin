import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What experimental mode shows. One or the other, never both.
enum ExperimentalView { look1999, orbit }

/// What the strands, messages and comets are made of.
enum OrbitStyle { particles, lines }

/// Device-local choices for the Orbit view. They change only how it looks.
class OrbitChoices extends ChangeNotifier {
  OrbitChoices._();

  static final OrbitChoices instance = OrbitChoices._();

  static const String viewKey = 'experimental_view';
  static const String styleKey = 'orbit_style';
  static const String strandsKey = 'orbit_max_strands';
  static const String plainKey = 'orbit_plain_words';
  static const String modelKey = 'orbit_plain_model';

  ExperimentalView _view = ExperimentalView.look1999;
  OrbitStyle _style = OrbitStyle.particles;
  int _maxStrands = 4;
  bool _plainWords = false;
  String? _plainModel;
  bool _changedByUser = false;

  ExperimentalView get view => _view;
  OrbitStyle get style => _style;

  /// How many agents twist together at most, 3 or 4.
  int get maxStrands => _maxStrands;

  /// Whether a light model from each agent's own provider rewords its thinking.
  /// Off by default, because it uses the account there.
  bool get plainWords => _plainWords;

  /// The model chosen for that, as `provider::model`. Null lets the server pick
  /// a light one.
  String? get plainModel => _plainModel;

  /// Restores the saved choices. A storage failure keeps the defaults.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // A slow read must not undo a tap that happened in the meantime.
      if (_changedByUser) return;
      T pick<T extends Enum>(List<T> all, String key, T otherwise) => all
          .firstWhere((v) => v.name == prefs.get(key), orElse: () => otherwise);
      _view = pick(ExperimentalView.values, viewKey, ExperimentalView.look1999);
      _style = pick(OrbitStyle.values, styleKey, OrbitStyle.particles);
      _maxStrands = prefs.get(strandsKey) == 3 ? 3 : 4;
      _plainWords = prefs.get(plainKey) == true;
      final model = prefs.get(modelKey);
      _plainModel = model is String && model.isNotEmpty ? model : null;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save(
    Future<void> Function(SharedPreferences prefs) write,
  ) async {
    _changedByUser = true;
    notifyListeners();
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // The choice still holds for this session.
    }
  }

  Future<void> setView(ExperimentalView view) {
    _view = view;
    return _save((prefs) => prefs.setString(viewKey, view.name));
  }

  Future<void> setStyle(OrbitStyle style) {
    _style = style;
    return _save((prefs) => prefs.setString(styleKey, style.name));
  }

  Future<void> setMaxStrands(int count) {
    _maxStrands = count == 3 ? 3 : 4;
    return _save((prefs) => prefs.setInt(strandsKey, _maxStrands));
  }

  Future<void> setPlainWords(bool on) {
    _plainWords = on;
    return _save((prefs) => prefs.setBool(plainKey, on));
  }

  Future<void> setPlainModel(String? model) {
    _plainModel = model;
    return _save(
      (prefs) => model == null
          ? prefs.remove(modelKey)
          : prefs.setString(modelKey, model),
    );
  }

  @visibleForTesting
  void reset() {
    _view = ExperimentalView.look1999;
    _style = OrbitStyle.particles;
    _maxStrands = 4;
    _plainWords = false;
    _plainModel = null;
    _changedByUser = false;
    notifyListeners();
  }
}
