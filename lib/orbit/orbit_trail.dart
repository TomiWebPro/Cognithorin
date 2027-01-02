import '../l10n/l10n.dart';
import 'orbit_engine.dart' show OrbitDoing;
import 'orbit_model.dart';
import 'orbit_star.dart';
import 'orbit_words.dart';

/// One step of an agent's chain of thought, in plain words.
class OrbitStep {
  OrbitStep({
    required this.doing,
    required this.text,
    this.raw = '',
    this.from,
    this.to,
    this.turn = 0,
    this.ok = true,
  });

  /// Words of the person in front of the screen.
  OrbitStep.said(this.text, {this.doing = OrbitDoing.message})
    : raw = '',
      from = OrbitAgent.humanId,
      to = null,
      turn = 0,
      ok = true;

  final OrbitDoing doing;

  /// The plain sentence from the fixed rules.
  String text;

  /// What a light model made of [raw], when that is switched on.
  String? reworded;

  /// The same as a few short steps, when it describes a sequence.
  List<String> parts = const [];

  /// Whether it happened while the view was open.
  bool live = true;

  /// The agent's own words, for those who want to read them.
  String raw;

  /// Who said this to the agent. Null when it comes from the agent itself.
  final String? from;

  /// Receiver of a message.
  final String? to;
  final int turn;
  final bool ok;

  String get shown => reworded ?? text;

  /// Whether it belongs to the talk between a person and the agent. It is shown
  /// in full, as it was written.
  bool get isTalk =>
      from == OrbitAgent.humanId || _isAnswer && to == OrbitAgent.humanId;
  bool _isAnswer = false;
}

/// What the picture has to react to.
class OrbitNews {
  const OrbitNews({
    this.doing,
    this.line,
    this.step = false,
    this.started = false,
    this.to,
    this.message,
    this.use,
  });

  final OrbitDoing? doing;
  final String? line;
  final bool step;
  final bool started;
  final String? to;
  final String? message;

  /// What it begins or stops using.
  final OrbitUse? use;
}

/// Reads the events of one run and keeps them as plain steps.
class OrbitTrail {
  OrbitTrail({
    required this.runId,
    required this.agentId,
    this.goal = '',
    this.running = true,
    this.said = false,
    Iterable<OrbitStep> before = const [],
    required this.resolve,
  }) {
    steps.addAll(before);
    if (said) _add(OrbitStep.said(goal));
  }

  final String runId;
  final String agentId;
  final String goal;
  bool running;

  /// Whether [goal] is what the person in front of the screen said here.
  final bool said;

  /// Whether the last words of the run were looked up, and how often that was
  /// tried.
  bool answered = false;
  int tries = 0;

  /// Whether it was asked to stop.
  bool stopping = false;

  /// What the person and the agent said to each other, for the next run.
  Iterable<OrbitStep> get talk => steps.where((s) => s.isTalk);

  /// Turns an agent id or name from a command into an agent id, or null.
  final String? Function(String who) resolve;

  final List<OrbitStep> steps = [];
  int cursor = 0;

  /// How many times in a row nothing new was found.
  int silent = 0;

  /// Whether the provider sends the answers themselves. If not, the text of a
  /// message is unknown and only its receiver can be shown.
  bool hasContent = false;

  static const _maxSteps = 300, _maxText = 12000;
  int _turn = 0;

  /// Set while old events are read to catch up.
  bool catchingUp = false;
  String _thinking = '', _content = '', _line = '';
  OrbitStep? _thought;
  List<Map<String, dynamic>> _commands = const [];

  void _add(OrbitStep step) {
    steps.add(step..live = !catchingUp);
    if (steps.length > _maxSteps) steps.removeAt(0);
  }

  /// Takes over one event and returns what is new, if anything.
  Iterable<OrbitNews> read(Map<String, dynamic> event) sync* {
    final seq = event['seq'];
    if (event['v'] != 1 ||
        seq is! int ||
        seq <= cursor ||
        event['run_id'] != runId ||
        event['agent_id'] != agentId) {
      return;
    }
    cursor = seq;
    final data = event['data'] is Map<String, dynamic>
        ? event['data'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final text = data['text'] is String ? data['text'] as String : '';
    switch (event['type']) {
      case 'run_started':
        yield OrbitNews(
          started: true,
          doing: OrbitDoing.thinking,
          line: tr('Thinking'),
        );
      case 'turn_started':
        _turn++;
      case 'inference_started':
        _thinking = _content = '';
        _thought = null;
        _commands = const [];
        _line = tr('Thinking');
        yield OrbitNews(doing: OrbitDoing.thinking, line: _line);
        yield const OrbitNews(use: OrbitUse(begins: true));
      case 'reasoning_delta':
        _thinking = _join(_thinking, text);
        yield* _think(_thinking, OrbitWords.thought(_thinking, growing: true));
      case 'content_delta':
        hasContent = true;
        _content = _join(_content, text);
        final spoken = OrbitWords.spoken(_content);
        if (_thinking.isEmpty && spoken.isNotEmpty) {
          yield* _think(spoken, OrbitWords.thought(spoken, growing: true));
        }
      case 'inference_finished':
        _commands = OrbitWords.commands(_content);
        yield const OrbitNews(use: OrbitUse(begins: false));
        for (final c in _commands) {
          if (c['app_id'] case final String app) {
            yield OrbitNews(use: OrbitUse.of(app, c, begins: true));
          }
        }
        final thought = _thought;
        if (thought != null) {
          yield* _think(thought.raw, OrbitWords.thought(thought.raw));
        }
        if (_thought == null && data['reasoning_present'] == true) {
          _add(
            OrbitStep(
              doing: OrbitDoing.thinking,
              text: tr(
                'Thought it over. This model keeps its thinking to itself.',
              ),
              turn: _turn,
            ),
          );
        }
      case 'tool_finished':
        yield* _tool(data);
      case 'error':
        final why = data['error'] is String ? data['error'] as String : '';
        _add(
          OrbitStep(
            doing: OrbitDoing.failed,
            text: tr('Something went wrong'),
            raw: why,
            turn: _turn,
            ok: false,
          ),
        );
        yield OrbitNews(
          doing: OrbitDoing.failed,
          line: tr('Something went wrong'),
        );
      case 'cancelled':
        yield* _end(tr('Stopped'), OrbitDoing.failed);
      case 'run_ended':
        running = false;
        final done = data['status'] == 'completed' || data['status'] == 'done';
        if (steps.lastOrNull?.doing == OrbitDoing.failed && !done) return;
        yield* _end(done ? tr('Done') : tr('Finished'), OrbitDoing.done);
    }
  }

  /// Takes over the last words of the run. They were read as a thought before,
  /// because only its end shows that nothing else followed.
  void conclude(String words) {
    words = words.trim();
    if (words.isEmpty) return;
    final thought = _thought;
    if (thought != null && thought.raw.trim() == words) steps.remove(thought);
    final at = steps.lastOrNull?.doing == OrbitDoing.done
        ? steps.length - 1
        : steps.length;
    steps.insert(
      at,
      OrbitStep(
          doing: OrbitDoing.message,
          text: words,
          to: said ? OrbitAgent.humanId : null,
          turn: _turn,
        )
        .._isAnswer = said
        ..live = !catchingUp,
    );
  }

  /// Notes that the run broke off without a word about it.
  void broke(String why) {
    if (steps.lastOrNull?.doing == OrbitDoing.failed) return;
    _add(
      OrbitStep(
        doing: OrbitDoing.failed,
        text: tr('Something went wrong'),
        raw: why,
        turn: _turn,
        ok: false,
      ),
    );
  }

  static String _join(String a, String b) {
    final all = a + b;
    return all.length <= _maxText ? all : all.substring(all.length - _maxText);
  }

  Iterable<OrbitNews> _think(String raw, String? plain) sync* {
    final thought = _thought;
    if (thought == null) {
      _add(
        _thought = OrbitStep(
          doing: OrbitDoing.thinking,
          text: plain ?? tr('Thinking'),
          raw: raw,
          turn: _turn,
        ),
      );
    } else {
      thought.raw = raw;
      if (plain != null) thought.text = plain;
    }
    if (plain != null && plain != _line) {
      _line = plain;
      yield OrbitNews(doing: OrbitDoing.thinking, line: plain);
    }
  }

  Iterable<OrbitNews> _tool(Map<String, dynamic> data) sync* {
    final command = data['command'] as Object?;
    var app = data['app_id'] as Object?;
    final ok = data['ok'] != false;
    // The results come in the order in which the commands were written.
    Map<String, dynamic>? written;
    for (final c in _commands) {
      // The server may report `open` for what was written as `open_app`.
      final wrote = '${c['command']}', did = '$command';
      if ((wrote.startsWith(did) || did.startsWith(wrote)) &&
          (app == null || (c['app_id'] ?? app) == app)) {
        written = c;
        break;
      }
    }
    if (written != null) _commands = [..._commands]..remove(written);
    app ??= written?['app_id'];
    if (app is String) {
      yield OrbitNews(
        use: OrbitUse.of(app, written ?? const {}, begins: false),
      );
    }

    final sent = written == null ? null : OrbitWords.sends(written);
    final to = sent == null ? null : resolve(sent.to);
    if (sent != null && to != null && ok) {
      final line = OrbitWords.message(sent.body);
      _add(
        OrbitStep(
          doing: OrbitDoing.message,
          text: line,
          raw: sent.body,
          to: to,
          turn: _turn,
        ),
      );
      yield OrbitNews(
        doing: OrbitDoing.message,
        line: line,
        step: true,
        to: to,
        message: line,
      );
      return;
    }
    final (:doing, :text) = OrbitWords.action(
      command is String ? command : null,
      app is String ? app : null,
      written ?? const {},
    );
    final line = ok ? text : tr('Did not work: {0}', [text]);
    _add(
      OrbitStep(
        doing: ok ? doing : OrbitDoing.failed,
        text: line,
        turn: _turn,
        ok: ok,
      ),
    );
    yield OrbitNews(
      doing: ok ? doing : OrbitDoing.failed,
      line: line,
      step: true,
    );
  }

  Iterable<OrbitNews> _end(String line, OrbitDoing doing) sync* {
    running = false;
    if (steps.lastOrNull?.doing != OrbitDoing.done) {
      _add(OrbitStep(doing: doing, text: line, turn: _turn));
    }
    yield OrbitNews(doing: doing, line: line, step: true);
  }
}

abstract final class OrbitTrailText {
  /// Stands for a message whose text the server does not show.
  static String get sent => tr('Sent a message');
}
