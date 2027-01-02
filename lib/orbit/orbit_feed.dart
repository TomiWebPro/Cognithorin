import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../dashboard/error_copy.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/models.dart';
import '../services/api_service/note_service.dart';
import '../services/api_service/provider_service.dart';
import '../services/api_service/run_service.dart';
import '../services/api_service/runtime_service.dart';
import 'orbit_choices.dart';
import 'orbit_engine.dart';
import 'orbit_model.dart';
import 'orbit_star.dart';
import 'orbit_trail.dart';
import 'orbit_words.dart';

/// Keeps an [OrbitEngine] in step with the real agents, and carries what the
/// person in front of the screen says to them.
///
/// Short requests, one after another, replace one open stream per agent,
/// because browsers allow only a few connections to one server.
class OrbitFeed extends ChangeNotifier {
  OrbitFeed({
    required ApiClient api,
    required this.engine,
    OrbitChoices? choices,
  }) : _runtimes = RuntimeService(api),
       _runs = RunService(api),
       _notes = NotesService(api),
       _providers = ProviderService(api),
       _choices = choices ?? OrbitChoices.instance;

  final OrbitEngine engine;
  final RuntimeService _runtimes;
  final ProviderService _providers;
  final RunService _runs;
  final NotesService _notes;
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

  String nameOf(String id) => id == OrbitAgent.humanId
      ? _choices.humanName
      : runtime(id)?.agent.name ?? id;

  /// What the server last said about an agent: its tabs, notes and so on.
  AgentRuntime? runtime(String id) =>
      _all.where((r) => r.agent.agentId == id).firstOrNull;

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
      // What was promised to go out does so, seen or not.
      if (!offline) await _sendWaiting();
      if (_closed) return;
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
      if (_round % 45 == 0) unawaited(_readStars());
      await _readRuns(_round.isEven);
      if (_closed) return;
      await _sendWaiting();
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
    final comets = engine.tight ? 1 : mostComets;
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
    // The person comes on top of the agents and is never a comet.
    engine.cast([...cast.strands, ?_choices.human], cast.comets);
    _attend();
    final left = _all.length - cast.strands.length - cast.comets.length;
    if (left != hidden) hidden = left;
    notifyListeners();
  }

  // ---- programs on this computer ----
  List<OrbitStar> _stars = const [];
  bool _asking = false, _noStars = false;

  /// Looks which of them answer. Older servers do not know the question, and
  /// only the administrator may ask it; then there are no stars.
  Future<void> _readStars() async {
    if (_asking || _noStars) return;
    _asking = true;
    try {
      final found = await _providers.getLocalServices();
      if (_closed) return;
      _stars = [for (final service in found) OrbitStar.of(service)];
      _castStars();
    } on ApiException catch (error) {
      _noStars = error.statusCode < 500;
    } catch (error) {
      debugPrint('Orbit could not ask for local programs: $error');
    } finally {
      _asking = false;
    }
  }

  void _castStars([Set<String> also = const {}]) => engine.castStars(
    OrbitStar.choose(
      _stars,
      busy: {...engine.busyStars, ...also},
      providers: {
        for (final f in engine.figures)
          if (!f.leaving) (f.agent.modelRef ?? '').split('::').first,
      },
    ),
  );

  void _use(String id, OrbitUse use) {
    final star = use.among(_stars, runtime(id)?.agent.modelRef);
    if (star == null) return;
    if (use.begins) _castStars({star.id});
    engine.useStar(id, star.id, begins: use.begins);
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
    final human =
        _choices.joined &&
        (who == _choices.humanName.toLowerCase() ||
            who == OrbitChoices.defaultName);
    return human ? OrbitAgent.humanId : null;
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
    bool awaited(String id) {
      final trail = _trails[id];
      return trail != null && trail.said && !trail.answered;
    }

    final watched = [
      ..._all.take(_maxWatched),
      ..._all.skip(_maxWatched).where((r) => awaited(r.agent.agentId)),
    ];
    for (final r in watched) {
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
    if (trail != null && !working && !trail.answered) await _readAnswer(trail);
    if (_closed || !identical(trail, _trails[id])) return;
    if (!working && !lookForNew) return;
    if (working) {
      final before = trail!.cursor;
      await _readEvents(trail, quiet: _catchUp);
      if (_closed) return;
      if (trail.running) {
        // After a restart the server knows no more events of a run, not even
        // its end. A long silence is checked against the run itself.
        trail.silent = trail.cursor == before ? trail.silent + 1 : 0;
        // One that breaks off before its first event is noticed sooner.
        final patience = trail.cursor == 0 ? 3 : 15;
        if (trail.silent % patience != patience - 1) return;
        final run = await _runs.latestRun(id);
        if (_closed) return;
        if (run != null && run.runId == trail.runId && !run.isTerminal) return;
        trail.running = false;
      }
      engine.setRunning(id, false);
      await _readAnswer(trail);
      cast();
      return;
    }
    final run = await _runs.latestRun(id);
    // A message may have started a run while this one was looked up.
    if (_closed || !identical(trail, _trails[id])) return;
    final firstLook = _met.add(id);
    if (run == null || run.runId == trail?.runId) return;
    trail = _trail(run);
    // The agent may have been off the screen until now.
    cast();
    // A run from before this page was opened is only caught up on.
    await _readEvents(trail, quiet: firstLook || _catchUp || run.isTerminal);
    if (_closed) return;
    engine.setRunning(id, trail.running, restart: trail.running);
    if (run.isTerminal) _answer(trail, run, quiet: true);
    cast();
  }

  OrbitTrail _trail(AgentRunRecord run, {bool said = false}) =>
      _trails[run.agentId] = OrbitTrail(
        runId: run.runId,
        agentId: run.agentId,
        goal: run.goal,
        running: !run.isTerminal,
        said: said,
        before: [...?_trails[run.agentId]?.talk],
        resolve: _who,
      );

  /// Looks up how a run ended. The server closes its books a moment after the
  /// last event.
  Future<void> _readAnswer(OrbitTrail trail) async {
    trail.answered = ++trail.tries >= 5;
    final run = await _runs.getRun(trail.agentId, trail.runId);
    if (_closed || !run.isTerminal) return;
    _answer(trail, run, quiet: _catchUp);
  }

  void _answer(OrbitTrail trail, AgentRunRecord run, {required bool quiet}) {
    trail
      ..answered = true
      ..catchingUp = quiet;
    final last = run.summary['final_response'];
    // After a run that was cut short, these may be commands.
    final words = last is! String
        ? ''
        : (run.status == 'completed' ? last : OrbitWords.spoken(last)).trim();
    trail.conclude(words);
    if (words.isEmpty && run.status == 'failed') trail.broke(run.error ?? '');
    trail.catchingUp = false;
    final id = trail.agentId;
    if (trail.said) {
      if (words.isNotEmpty && !quiet) {
        final line = _brief(words);
        engine
          ..act(id, doing: OrbitDoing.message, line: line)
          ..send(id, OrbitAgent.humanId, line);
      }
      _attend();
    }
    notifyListeners();
  }

  /// Agents whose runs were looked at before.
  final Set<String> _met = {};

  Future<void> _readEvents(OrbitTrail trail, {required bool quiet}) async {
    OrbitNews? last;
    final inUse = <OrbitUse>[];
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
          final use = news.use;
          if (quiet && use != null) {
            use.begins
                ? inUse.add(use)
                : inUse.removeWhere((u) => u.app == use.app);
          } else if (quiet) {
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
      for (final use in inUse) {
        _use(trail.agentId, use);
      }
    }
    if (trail.cursor != before) notifyListeners();
  }

  // ---- what the person says ----

  /// How much an agent is told at once. The server cuts off what is longer.
  static const int longest = 4000;

  /// Words on their way. A run cannot be spoken to, so they wait until the one
  /// that is under way ends.
  final Map<String, List<String>> _waiting = {};
  final Set<String> _sending = {};

  /// What was sent without hearing whether it arrived, and the run before it.
  final Map<String, ({String words, String? before})> _inDoubt = {};

  /// Words the server refused, to be written again, and why.
  final Map<String, String> _returned = {};
  final Map<String, String> trouble = {};

  String? waitingFor(String id) => _waiting[id]?.join('\n');
  bool isSending(String id) => _sending.contains(id);

  /// Takes back what still waits.
  String? withdraw(String id) {
    if (isSending(id)) return null;
    final words = waitingFor(id);
    _waiting.remove(id);
    _inDoubt.remove(id);
    notifyListeners();
    return words;
  }

  String? takeReturned(String id) => _returned.remove(id);

  /// Gives an agent something to do or to answer. What becomes of it shows in
  /// [waitingFor], [trouble] and the agent's trail. False when it is too long.
  bool say(String id, String words) {
    words = words.trim();
    trouble.remove(id);
    final all = _waiting[id] ?? const [];
    final ok = [...all, words].join('\n').length <= longest;
    if (ok && words.isNotEmpty) {
      _waiting[id] = [...all, words];
      if (!(_trails[id]?.running ?? false)) unawaited(_send(id));
    } else if (!ok) {
      trouble[id] = tr('That is too long for one message.');
    }
    notifyListeners();
    return ok;
  }

  Future<void> _sendWaiting() async {
    for (final id in _waiting.keys.toList()) {
      if (_closed) return;
      if (resting || !(_trails[id]?.running ?? false)) await _send(id);
    }
  }

  Future<void> _send(String id) async {
    if (!_sending.add(id)) return;
    try {
      // The last look may be a moment old, or the run be somebody else's.
      final now = await _runs.latestRun(id);
      if (_closed) return;
      final doubt = _inDoubt.remove(id);
      if (doubt != null &&
          now != null &&
          now.runId != doubt.before &&
          now.goal == doubt.words) {
        return _arrived(id, now, doubt.words);
      }
      if (now != null && !now.isTerminal) return;
      final words = waitingFor(id);
      if (words == null) return;
      _inDoubt[id] = (words: words, before: now?.runId);
      final run = await _runs.startRun(id, goal: words);
      if (_closed) return;
      _inDoubt.remove(id);
      _arrived(id, run, words);
    } catch (error) {
      if (_closed) return;
      // While the server is away it is tried again. A refusal is final.
      if (error is ApiException && error.statusCode < 500) {
        trouble[id] = humanErrorCopy(error, context: 'Orbit message');
        final words = waitingFor(id);
        _waiting.remove(id);
        _inDoubt.remove(id);
        if (words != null) _returned[id] = words;
      } else {
        debugPrint('Orbit could not send yet: $error');
      }
    } finally {
      _sending.remove(id);
      if (!_closed) notifyListeners();
    }
  }

  void _arrived(String id, AgentRunRecord run, String words) {
    final left = waitingFor(id)!.substring(words.length).trim();
    left.isEmpty ? _waiting.remove(id) : _waiting[id] = [left];
    _met.add(id);
    if (_trails[id]?.runId != run.runId) {
      final trail = _trail(run, said: true);
      cast();
      engine.setRunning(id, trail.running, restart: trail.running);
    }
    _speak(id, _brief(words));
  }

  static String _brief(String words, {int most = 52}) =>
      OrbitWords.clip(words, most: most) == words && !words.contains('\n')
      ? words
      : OrbitWords.message(words, most: most);

  /// Leaves a note. An agent sees its notes in every step, so this reaches it
  /// even in the middle of its work, but does not make it start any.
  Future<bool> leaveNote(String id, String words) => _do(id, () async {
    await _notes.createNote(
      id,
      title: _choices.humanName,
      content: words.trim(),
    );
    if (_closed) return;
    final line = tr('A note: {0}', [_brief(words.trim(), most: 44)]);
    _trails[id]?.steps.add(
      OrbitStep.said(words.trim(), doing: OrbitDoing.note),
    );
    _speak(id, line);
    _round = 0;
  }, words);

  /// Asks an agent to stop what it is doing.
  Future<bool> stop(String id) => _do(id, () async {
    final trail = _trails[id];
    if (trail == null || !trail.running) return;
    await _runs.cancelRun(id, trail.runId);
    if (_closed) return;
    trail.stopping = true;
    _speak(id, tr('Please stop'));
  });

  /// Does [what]; when that fails, [words] go back to where they were written.
  Future<bool> _do(
    String id,
    Future<void> Function() what, [
    String? words,
  ]) async {
    trouble.remove(id);
    try {
      await what();
      return true;
    } catch (error) {
      if (!_closed) trouble[id] = humanErrorCopy(error, context: 'Orbit');
      if (words != null) _returned[id] = words;
      return false;
    } finally {
      if (!_closed) notifyListeners();
    }
  }

  /// Shows in the picture that the person said something to an agent.
  void _speak(String id, String line) {
    engine
      ..act(
        OrbitAgent.humanId,
        doing: OrbitDoing.message,
        line: line,
        step: true,
      )
      ..send(OrbitAgent.humanId, id, line);
  }

  /// The person's strand is bright while an answer is awaited.
  void _attend() => engine.setRunning(
    OrbitAgent.humanId,
    _trails.values.any((t) => t.said && t.running),
  );

  void _tell(String id, OrbitNews news) {
    final use = news.use;
    if (use != null) return _use(id, use);
    engine.act(id, doing: news.doing, line: news.line, step: news.step);
    final to = news.to;
    if (to != null) engine.send(id, to, news.message ?? '');
  }
}
