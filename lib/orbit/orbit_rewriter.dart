import 'dart:async';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import 'orbit_choices.dart';
import 'orbit_engine.dart';
import 'orbit_feed.dart';
import 'orbit_trail.dart';
import 'orbit_words.dart';

/// Lets a light model reword what agents think and write, while that is
/// switched on. The fixed rules show first and stay when this fails, so nothing
/// ever waits for it.
class OrbitRewriter extends ChangeNotifier {
  OrbitRewriter({
    required ApiClient api,
    required this.feed,
    required this.engine,
    OrbitChoices? choices,
  }) : _api = api, // ignore: prefer_initializing_formals
       _choices = choices ?? OrbitChoices.instance;

  final ApiClient _api;
  final OrbitFeed feed;
  final OrbitEngine engine;
  final OrbitChoices _choices;

  static const _every = Duration(seconds: 6);
  static const _most = 4, _mostOpened = 8;

  Timer? _timer;
  bool _closed = false;

  /// The agent whose chain of thought is open. It is served first, and only
  /// for it are older steps reworded too.
  String? opened;

  /// The light model that worked last, by agent.
  final Map<String, String> _model = {};

  /// Agents whose provider offers no light model, or refused too often.
  final Set<String> _without = {};
  final Map<String, int> _failures = {};
  String? _chosen;

  String? modelOf(String agentId) => _model[agentId];
  bool isWithout(String agentId) =>
      _choices.plainWords && _without.contains(agentId);

  void start() => _timer = Timer(_every ~/ 3, _tick);

  /// Opens or closes an agent's chain of thought.
  void open(String? agentId) {
    opened = agentId;
    if (agentId == null || _timer == null || !_choices.plainWords) return;
    _timer!.cancel();
    _timer = Timer(const Duration(milliseconds: 200), _tick);
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    _timer?.cancel();
    if (_choices.plainWords && !feed.offline && !feed.resting) {
      if (_chosen != _choices.plainModel) {
        _chosen = _choices.plainModel;
        _model.clear();
        _without.clear();
        _failures.clear();
      }
      final shown = [for (final f in engine.figures) f.agent.id];
      for (final id in {?opened, ...shown}) {
        if (_closed || !_choices.plainWords) break;
        await _reword(id);
      }
    }
    if (!_closed) _timer = Timer(_every, _tick);
  }

  /// Steps worth rewording: thoughts that are complete, and messages.
  List<OrbitStep> _open(OrbitTrail trail, {required bool all}) {
    final steps = trail.steps, found = <OrbitStep>[];
    for (var i = steps.length - 1; i >= 0; i--) {
      final step = steps[i];
      final thought = step.doing == OrbitDoing.thinking;
      if (!thought && step.doing != OrbitDoing.message) continue;
      // What is said between a person and an agent stays as it was written.
      if (step.isTalk) continue;
      if (step.reworded != null || step.raw.trim().length < 12) continue;
      if (!all && !step.live) break;
      // The newest thought may still be growing.
      if (thought && trail.running && i == steps.length - 1) continue;
      found.add(step);
      if (found.length == (all ? _mostOpened : _most)) break;
    }
    return found;
  }

  Future<void> _reword(String id) async {
    final trail = feed.trail(id);
    if (trail == null || _without.contains(id)) return;
    final steps = _open(trail, all: id == opened);
    if (steps.isEmpty) return;
    try {
      final reply = await _api.post(
        '/agents/${Uri.encodeComponent(id)}/plain-words',
        body: {
          'texts': [for (final s in steps) s.raw],
          'language': AppLanguageChoice.instance.current.locale.languageCode,
          'model': _choices.plainModel ?? _model[id],
        },
      );
      if (_closed) return;
      final model = reply['model'], items = reply['items'];
      if (model is! String || items is! List || items.length != steps.length) {
        _without.add(id);
        notifyListeners();
        return;
      }
      _model[id] = model;
      _failures.remove(id);
      for (final (i, item) in items.indexed) {
        if (item is! Map || item['line'] is! String) continue;
        _apply(id, steps[i], item);
      }
    } catch (error) {
      if (_closed) return;
      debugPrint('Orbit could not reword: $error');
      // The remembered model may be gone; the server picks anew.
      _model.remove(id);
      final tries = _failures.update(id, (n) => n + 1, ifAbsent: () => 1);
      final missing = error is ApiException && error.statusCode == 404;
      if (missing || tries >= 3) _without.add(id);
    }
    notifyListeners();
  }

  void _apply(String id, OrbitStep step, Map<dynamic, dynamic> item) {
    final before = step.shown;
    step
      ..reworded = OrbitWords.clip(item['line'] as String, most: 120)
      ..parts = [
        for (final part in item['steps'] is List ? item['steps'] as List : [])
          if (part is String && part.trim().isNotEmpty) part.trim(),
      ];
    final f = engine.find(id);
    if (f != null && f.line == before) {
      engine.act(
        id,
        doing: f.doing,
        line: OrbitWords.clip(step.reworded!, most: 64),
      );
    }
    if (step.to != null) {
      for (final m in engine.messages) {
        if (m.from.agent.id == id &&
            m.to.agent.id == step.to &&
            m.text == before) {
          m.text = OrbitWords.clip(step.reworded!, most: 52);
        }
      }
    }
  }
}
