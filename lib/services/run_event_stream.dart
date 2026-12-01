import 'dart:async';

import 'api_service/models.dart';
import 'api_service/runtime_service.dart';

/// Interim live lane for the Agent World (Issues #355/#356).
///
/// The backend exposes no run-event stream yet (no WebSocket/SSE route, no
/// versioned run-event schema), so the client cannot observe inference deltas,
/// tool calls, or approvals as they happen — and it must not fabricate them.
/// What it *can* do honestly is poll the runtime snapshot it already reads and
/// reconcile consecutive snapshots into a versioned, monotonically sequenced
/// event log: run started/ended, tabs changed, memory changed, alarms changed.
/// When the backend gains a real stream, this type is the client side of its
/// contract: sequence IDs, replay-from-cursor, and "never invent reasoning"
/// carry over unchanged.
class RunEvent {
  /// Monotonic sequence within one poller lifetime. Never reused, never reset.
  final int seq;

  /// `run_started`, `run_ended`, `tabs_changed`, `memory_changed`,
  /// `alarms_changed`, `capabilities_changed`, `snapshot`.
  final String kind;
  final String summary;
  final DateTime at;

  const RunEvent({
    required this.seq,
    required this.kind,
    required this.summary,
    required this.at,
  });
}

/// Polls [RuntimeService.getAgentRuntime] and emits reconciled [RunEvent]s.
///
/// The fetch function is injectable so the reconciliation logic is unit
/// testable without HTTP. The poller never emits provider thinking/reasoning
/// content: snapshots contain none, and absence is reported, not filled in.
class RunEventPoller {
  final Future<AgentRuntime> Function() _fetch;
  final Duration interval;
  final void Function(List<RunEvent> events)? onEvents;
  final void Function(AgentRuntime snapshot)? onSnapshot;
  final void Function(Object error)? onError;

  final List<RunEvent> _log = [];
  Timer? _timer;
  int _nextSeq = 1;
  bool _running = false;
  AgentRuntime? _previous;

  RunEventPoller(
    this._fetch, {
    this.interval = const Duration(seconds: 15),
    this.onEvents,
    this.onSnapshot,
    this.onError,
  });

  /// All events emitted so far, oldest first. Supports replay from any
  /// sequence: `log.where((e) => e.seq > lastSeenSeq)`.
  List<RunEvent> eventsAfter(int lastSeenSeq) =>
      _log.where((e) => e.seq > lastSeenSeq).toList();

  List<RunEvent> get events => List.unmodifiable(_log);

  DateTime? get lastPollAt => _lastPollAt;
  DateTime? _lastPollAt;

  void start() {
    if (_running) return;
    _running = true;
    _timer = Timer.periodic(interval, (_) => poll());
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  /// One poll cycle. Public so the world screen's "Refresh now" reuses the
  /// same reconciled path as the timer.
  Future<void> poll() async {
    try {
      final current = await _fetch();
      _lastPollAt = DateTime.now();
      final fresh = reconcile(_previous, current);
      _previous = current;
      onSnapshot?.call(current);
      if (fresh.isNotEmpty) {
        _log.addAll(fresh);
        onEvents?.call(List.unmodifiable(fresh));
      }
    } catch (e) {
      onError?.call(e);
    }
  }

  /// Diff two snapshots into sequenced events. Pure and unit-tested.
  List<RunEvent> reconcile(AgentRuntime? previous, AgentRuntime current) {
    final out = <RunEvent>[];
    void emit(String kind, String summary) {
      out.add(RunEvent(
        seq: _nextSeq++,
        kind: kind,
        summary: summary,
        at: DateTime.now(),
      ));
    }

    if (previous == null) {
      emit('snapshot',
          'Connected to live snapshot polling for ${current.agent.name}.');
      return out;
    }
    if (previous.agent.status != current.agent.status) {
      if (_isRunning(current.agent.status) &&
          !_isRunning(previous.agent.status)) {
        emit('run_started',
            '${current.agent.name} started (status ${current.agent.status}).');
      } else if (!_isRunning(current.agent.status) &&
          _isRunning(previous.agent.status)) {
        emit('run_ended',
            '${current.agent.name} settled (status ${current.agent.status}).');
      } else {
        emit('run_ended',
            'Status changed: ${previous.agent.status} → ${current.agent.status}.');
      }
    }
    final prevTabs = previous.openTabs.map((t) => t.tabId).toSet();
    final curTabs = current.openTabs.map((t) => t.tabId).toSet();
    final opened = curTabs.difference(prevTabs);
    final closed = prevTabs.difference(curTabs);
    if (opened.isNotEmpty || closed.isNotEmpty) {
      final parts = <String>[];
      if (opened.isNotEmpty) parts.add('opened ${opened.join(', ')}');
      if (closed.isNotEmpty) parts.add('closed ${closed.join(', ')}');
      emit('tabs_changed', 'Tabs ${parts.join('; ')}.');
    }
    if (previous.notesCount != current.notesCount ||
        previous.diaryCount != current.diaryCount ||
        previous.recentActions.length != current.recentActions.length) {
      emit('memory_changed',
          'Memory changed (notes ${previous.notesCount}→${current.notesCount}, '
          'diary ${previous.diaryCount}→${current.diaryCount}, '
          'actions ${previous.recentActions.length}→${current.recentActions.length}).');
    }
    final prevAlarms = previous.alarms.map(_alarmKey).toSet();
    final curAlarms = current.alarms.map(_alarmKey).toSet();
    if (prevAlarms.length != curAlarms.length ||
        !prevAlarms.containsAll(curAlarms)) {
      emit('alarms_changed',
          'Alarms changed (${prevAlarms.length}→${curAlarms.length}).');
    }
    if (previous.installedAppsCount != current.installedAppsCount ||
        previous.enabledAppsCount != current.enabledAppsCount) {
      emit('capabilities_changed',
          'Capabilities changed (installed '
          '${previous.installedAppsCount}→${current.installedAppsCount}, '
          'enabled ${previous.enabledAppsCount}→${current.enabledAppsCount}).');
    }
    return out;
  }

  static bool _isRunning(String status) =>
      status == 'active' || status == 'running';

  static String _alarmKey(AlarmRecord a) =>
      '${a.id}|${a.alarmTime}|${a.message}|${a.triggered}';

  void dispose() => stop();
}

/// Convenience constructor wired to the real service.
RunEventPoller runtimePoller(
  RuntimeService service,
  String agentId, {
  Duration interval = const Duration(seconds: 15),
  void Function(List<RunEvent> events)? onEvents,
  void Function(AgentRuntime snapshot)? onSnapshot,
  void Function(Object error)? onError,
}) =>
    RunEventPoller(
      () => service.getAgentRuntime(agentId),
      interval: interval,
      onEvents: onEvents,
      onSnapshot: onSnapshot,
      onError: onError,
    );
