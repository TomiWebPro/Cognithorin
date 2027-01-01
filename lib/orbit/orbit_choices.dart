import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'orbit_model.dart';

/// What experimental mode shows. One or the other, never both.
enum ExperimentalView { look1999, orbit }

/// What the strands, messages and comets are made of.
enum OrbitStyle { particles, lines }

/// Device-local choices for the Orbit view. They change only how it looks and
/// whether the person in front of it takes part.
class OrbitChoices extends ChangeNotifier {
  OrbitChoices._();

  static final OrbitChoices instance = OrbitChoices._();

  static const String viewKey = 'experimental_view';
  static const String styleKey = 'orbit_style';
  static const String strandsKey = 'orbit_max_strands';
  static const String plainKey = 'orbit_plain_words';
  static const String modelKey = 'orbit_plain_model';
  static const String joinedKey = 'orbit_human';
  static const String nameKey = 'orbit_human_name';
  static const String colorKey = 'orbit_human_color';

  static const String defaultName = 'human';
  static const int longestName = 24;
  static const Color defaultColor = Color(0xFFD4BE88);

  ExperimentalView _view = ExperimentalView.look1999;
  OrbitStyle _style = OrbitStyle.particles;
  int _maxStrands = 4;
  bool _plainWords = false;
  String? _plainModel;
  bool _joined = false;
  String _name = defaultName;
  Color _color = defaultColor;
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

  /// Whether the person in front of the screen is one of the strands.
  bool get joined => _joined;
  String get humanName => _name;
  Color get humanColor => _color;

  /// That person as a strand, or null while they only watch.
  OrbitAgent? get human => !_joined
      ? null
      : OrbitAgent.human(
          name: _name,
          ink: [
            for (final part in [_color.r, _color.g, _color.b])
              (part * 255).round(),
          ],
        );

  /// Keeps a colour as quiet and as bright as those of the agents.
  static Color quiet(Color color) {
    final hsv = HSVColor.fromColor(color.withValues(alpha: 1));
    return hsv
        .withSaturation(hsv.saturation.clamp(0, .42))
        .withValue(hsv.value.clamp(.74, .88))
        .toColor();
  }

  static String _named(String name) {
    final short = name.trim().characters.take(longestName).toString().trim();
    return short.isEmpty ? defaultName : short;
  }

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
      _joined = prefs.get(joinedKey) == true;
      final name = prefs.get(nameKey), color = prefs.get(colorKey);
      _name = _named(name is String ? name : '');
      _color = color is int ? quiet(Color(color)) : defaultColor;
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

  Future<void> setJoined(bool joined) {
    _joined = joined;
    return _save((prefs) => prefs.setBool(joinedKey, joined));
  }

  Future<void> setHumanName(String name) {
    _name = _named(name);
    return _save((prefs) => prefs.setString(nameKey, _name));
  }

  Future<void> setHumanColor(Color color) {
    _color = quiet(color);
    return _save((prefs) => prefs.setInt(colorKey, _color.toARGB32()));
  }

  @visibleForTesting
  void reset() {
    _view = ExperimentalView.look1999;
    _style = OrbitStyle.particles;
    _maxStrands = 4;
    _plainWords = false;
    _plainModel = null;
    _joined = false;
    _name = defaultName;
    _color = defaultColor;
    _changedByUser = false;
    notifyListeners();
  }
}
