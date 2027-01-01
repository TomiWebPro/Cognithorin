import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/api_service/api_client.dart';
import '../services/api_service/models.dart';
import '../services/api_service/run_service.dart';
import '../services/api_service/runtime_service.dart';
import 'orbit_choices.dart';
import 'orbit_engine.dart';
import 'orbit_model.dart';
import 'orbit_trail.dart';

/// Keeps an [OrbitEngine] in step with the real agents.
///
/// It only reads. Short requests, one after another, replace one open stream
/// per agent, because browsers allow only a few connections to one server.
class OrbitFeed extends ChangeNotifier {
  OrbitFeed({
    required ApiClient api,
    required this.engine,
    OrbitChoices? choices,
  }) : _runtimes = RuntimeService(api),
       _runs = RunService(api),
       _choices = choices ?? OrbitChoices.instance;

  final OrbitEngine engine;
  final RuntimeService _runtimes;
  final RunService _runs;
  final OrbitChoices _choices;
  final http.Client _client = http.Client();

  static const _every = Duration(seconds: 1);
  static const _maxWatched = 12, _page = 200;

  Timer? _timer;
  bool _closed = false;
  int _round = 0;

  List<AgentRuntime> _all = const [];
  final Map<String, OrbitTrail> _trails = {};
  final Set<String> _seenActions = {};
  bool _first = true;

  /// True once the agents were read for the first time.
  bool loaded = false;

  /// True while the server does not answer.
  bool offline = false;

  /// True while nobody can see the view. Nothing is read then, and nothing is
  /// sent to a model.
  bool resting = false;
  bool _catchUp = false;

  /// Agents that do not fit on the screen.
  int hidden = 0;

  List<AgentRecord> get agents => [for (final r in _all) r.agent];
  OrbitTrail? trail(String agentId) => _trails[agentId];

  String nameOf(String id) =>
      _all.where((r) => r.agent.agentId == id).firstOrNull?.agent.name ?? id;

  void start() {
    _choices.addListener(cast);
    unawaited(_tick());
  }

  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    _choices.removeListener(cast);
    _client.close();
    super.dispose();
  }

  Future<void> _tick() async {
    if (resting) {
      _catchUp = true;
      _timer = Timer(_every, _tick);
      return;
    }
    if (_catchUp) {
      // What happened meanwhile is taken note of, but not played back.
      _first = true;
      _round = 0;
    }
    try {
      if (_round % 3 == 0) await _readAgents();
      if (_closed) return;
      await _readRuns(_round.isEven);
      if (_closed) return;
      _catchUp = resting;
      _round++;
      if (offline) {
        offline = false;
        notifyListeners();
      }
    } catch (error) {
      if (_closed) return;
      debugPrint('Orbit could not read the agents: $error');
      _round = 0;
      if (!offline) {
        offline = true;
        notifyListeners();
      }
    }
    if (!_closed) _timer = Timer(offline ? _every * 3 : _every, _tick);
  }

  Future<void> _readAgents() async {
    final all = await _runtimes.getAllRuntimes();
    if (_closed) return;
    _all = [
      for (final r in all)
        if (r.agent.status.toLowerCase() != 'paused') r,
    ];
    loaded = true;
    cast();
    _readActions();
    _first = false;
  }

  static String _latest(AgentRuntime r) => r.recentActions.fold(
    '',
    (latest, a) =>
        (a.createdAt ?? '').compareTo(latest) > 0 ? a.createdAt! : latest,
  );

  /// Puts the agents on screen: working ones first, then the latest active.
  void cast() {
    if (_closed) return;
    final order = [..._all]
      ..sort((a, b) {
        int busy(AgentRuntime r) =>
            _trails[r.agent.agentId]?.running ?? false ? 0 : 1;
        final work = busy(a) - busy(b);
        return work != 0 ? work : _latest(b).compareTo(_latest(a));
      });
    final strands = _choices.maxStrands;
    final comets = engine.tight ? 1 : 2;
    // Whoever is on screen stays, as long as nobody hidden needs the place.
    final room = strands + comets;
    final stay = order
        .where((r) => engine.find(r.agent.agentId) != null)
        .toList();
    final working = order.where(
      (r) => _trails[r.agent.agentId]?.running ?? false,
    );
    final shown = <AgentRuntime>{...working, ...stay, ...order}.take(room);
    final cast = castOrbit(
      [
        for (final r in shown)
          OrbitAgent(
            id: r.agent.agentId,
            name: r.agent.name,
            modelRef: r.agent.modelRef,
          ),
      ],
      maxStrands: strands,
      maxComets: comets,
      before: {
        for (final f in engine.comets)
          if (!f.leaving) f.agent.id,
      },
    );
    engine.cast(cast.strands, cast.comets);
    final left = _all.length - cast.strands.length - cast.comets.length;
    if (left != hidden) hidden = left;
    notifyListeners();
  }

  /// Finds an agent by its id or name, as agents write either.
  String? _who(String text) {
    final who = text.trim().toLowerCase();
    for (final r in _all) {
      if (r.agent.agentId.toLowerCase() == who ||
          r.agent.name.toLowerCase() == who) {
        return r.agent.agentId;
      }
    }
    return null;
  }

  static final _sent = RegExp(r'-> id=\S+ to=(\S+)');

  /// Messages also leave a line in the sender's history. It names only the
  /// receiver, so it is used only when the run itself does not show the text.
  void _readActions() {
    for (final r in _all) {
      final id = r.agent.agentId;
      for (final action in r.recentActions) {
        final match = _sent.firstMatch(action.summary);
        if (match == null) continue;
        if (!_seenActions.add('$id ${action.createdAt} ${action.summary}')) {
          continue;
        }
        if (_first || (_trails[id]?.hasContent ?? false)) continue;
        final to = _who(match[1]!);
        if (to != null) engine.send(id, to, OrbitTrailText.sent);
      }
    }
  }

  Future<void> _readRuns(bool lookForNew) async {
    for (final r in _all.take(_maxWatched).toList()) {
      if (_closed) return;
      try {
        await _readRun(r.agent.agentId, lookForNew);
      } on ApiException catch (error) {
        // One agent that was deleted, or one run the server has forgotten, is
        // no reason to stop watching the others.
        if (error.statusCode < 400 || error.statusCode >= 500) rethrow;
        _trails[r.agent.agentId]?.running = false;
        engine.setRunning(r.agent.agentId, false);
      }
    }
  }

  Future<void> _readRun(String id, bool lookForNew) async {
    var trail = _trails[id];
    final working = trail?.running ?? false;
    if (!working && !lookForNew) return;
    if (working) {
      final before = trail!.cursor;
      await _readEvents(trail, quiet: _catchUp);
      if (_closed) return;
      if (trail.running) {
        // After a restart the server knows no more events of a run, not even
        // its end. A long silence is checked against the run itself.
        trail.silent = trail.cursor == before ? trail.silent + 1 : 0;
        if (trail.silent % 15 != 14) return;
        final run = await _runs.latestRun(id);
        if (_closed) return;
        if (run != null && run.runId == trail.runId && !run.isTerminal) return;
        trail.running = false;
      }
      engine.setRunning(id, false);
      cast();
      return;
    }
    final run = await _runs.latestRun(id);
    if (_closed) return;
    final firstLook = _met.add(id);
    if (run == null || run.runId == trail?.runId) return;
    trail = _trails[id] = OrbitTrail(
      runId: run.runId,
      agentId: id,
      goal: run.goal,
      running: !run.isTerminal,
      resolve: _who,
    );
    // The agent may have been off the screen until now.
    cast();
    // A run from before this page was opened is only caught up on.
    await _readEvents(trail, quiet: firstLook || _catchUp || run.isTerminal);
    if (_closed) return;
    engine.setRunning(id, trail.running, restart: trail.running);
    cast();
  }

  /// Agents whose runs were looked at before.
  final Set<String> _met = {};

  Future<void> _readEvents(OrbitTrail trail, {required bool quiet}) async {
    OrbitNews? last;
    final before = trail.cursor;
    trail.catchingUp = quiet;
    // The server hands out a limited number of events at once.
    for (var page = 0; page < 25; page++) {
      final from = trail.cursor;
      var count = 0;
      await for (final event in _runs.events(
        trail.agentId,
        trail.runId,
        afterSeq: from,
        client: _client,
        follow: false,
      )) {
        if (_closed) return;
        count++;
        for (final news in trail.read(event)) {
          if (quiet) {
            last = news;
          } else {
            _tell(trail.agentId, news);
          }
        }
      }
      if (_closed || count < _page || trail.cursor == from) break;
    }
    trail.catchingUp = false;
    if (last != null && trail.running) {
      _tell(trail.agentId, OrbitNews(doing: last.doing, line: last.line));
    }
    if (trail.cursor != before) notifyListeners();
  }

  void _tell(String id, OrbitNews news) {
    engine.act(id, doing: news.doing, line: news.line, step: news.step);
    final to = news.to;
    if (to != null) engine.send(id, to, news.message ?? '');
  }
}
