import 'dart:async';

import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/run_service.dart';
import 'package:cognithor_frontend/services/connection_policy.dart';
import 'package:cognithor_frontend/services/run_event_stream.dart';
import 'package:flutter_test/flutter_test.dart';

AgentRuntime _runtime({
  String status = 'active',
  List<String> tabs = const [],
  int notesCount = 0,
  int diaryCount = 0,
  int actions = 0,
  int installed = 0,
  int enabled = 0,
}) {
  return AgentRuntime(
    agent: AgentRecord(
      agentId: 'a1',
      name: 'Agent',
      contextWindow: 4096,
      maxPastActions: 15,
      agentCanChangeMaxPastActions: false,
      showContextWindow: true,
      showNotes: true,
      showDiary: true,
      showTime: true,
      status: status,
    ),
    recentActions: List.generate(
      actions,
      (i) => RecentAction(role: 'user', content: 'c$i', summary: 's$i'),
    ),
    notesCount: notesCount,
    diaryCount: diaryCount,
    openTabs: tabs
        .map((t) => TabRecord(tabId: t, appId: 'agent_mail'))
        .toList(),
    installedAppsCount: installed,
    enabledAppsCount: enabled,
  );
}

void main() {
  group('connection_policy (Issue #360)', () {
    test('loopback hosts never need confirmation', () {
      for (final host in [
        'localhost',
        'LOCALHOST',
        '127.0.0.1',
        '127.0.0.2',
        '::1',
        '[::1]',
      ]) {
        expect(isLoopbackHost(host), isTrue, reason: host);
        expect(
          requiresInsecureHttpConfirmation('http://$host:4464'),
          isFalse,
          reason: host,
        );
      }
    });

    test('non-loopback http requires confirmation; https does not', () {
      expect(
        requiresInsecureHttpConfirmation('http://192.168.1.50:4464'),
        isTrue,
      );
      expect(
        requiresInsecureHttpConfirmation('http://example.com/token'),
        isTrue,
      );
      expect(
        requiresInsecureHttpConfirmation('https://192.168.1.50:4464'),
        isFalse,
      );
      expect(requiresInsecureHttpConfirmation('https://example.com'), isFalse);
    });

    test('malformed URLs fail closed to no-confirmation', () {
      expect(requiresInsecureHttpConfirmation(''), isFalse);
      expect(requiresInsecureHttpConfirmation('not a url'), isFalse);
    });
  });

  group('run_event_stream reconcile (Issues #355/#356)', () {
    test('overlapping polls share one request', () async {
      final response = Completer<AgentRuntime>();
      var calls = 0;
      final snapshots = <AgentRuntime>[];
      final poller = RunEventPoller(() {
        calls++;
        return response.future;
      }, onSnapshot: snapshots.add);
      final first = poller.poll();
      final second = poller.poll();
      expect(calls, 1);
      response.complete(_runtime());
      await Future.wait([first, second]);
      expect(snapshots, hasLength(1));
      await poller.poll();
      expect(calls, 2);
    });

    test('first snapshot emits a single snapshot event', () {
      final poller = RunEventPoller(() async => _runtime());
      final events = poller.reconcile(null, _runtime());
      expect(events, hasLength(1));
      expect(events.first.kind, 'snapshot');
      expect(events.first.seq, 1);
    });

    test('unchanged snapshot emits nothing', () {
      final poller = RunEventPoller(() async => _runtime());
      poller.reconcile(null, _runtime());
      expect(poller.reconcile(_runtime(), _runtime()), isEmpty);
    });

    test(
      'status/tabs/memory/alarms/capabilities diffs emit sequenced events',
      () {
        final poller = RunEventPoller(() async => _runtime());
        poller.reconcile(null, _runtime());
        final events = poller.reconcile(
          _runtime(),
          _runtime(
            status: 'idle',
            tabs: ['t1'],
            notesCount: 2,
            installed: 1,
            enabled: 1,
          ),
        );
        final kinds = events.map((e) => e.kind).toSet();
        expect(
          kinds,
          containsAll([
            'status_changed',
            'tabs_changed',
            'memory_changed',
            'capabilities_changed',
          ]),
        );
        final seqs = events.map((e) => e.seq).toList();
        expect(seqs, orderedEquals([2, 3, 4, 5]));
      },
    );

    test('eventsAfter replays from a cursor', () async {
      var current = _runtime();
      final poller = RunEventPoller(() async => current);
      await poller.poll();
      current = _runtime(status: 'idle', tabs: ['t1']);
      await poller.poll();
      final replay = poller.eventsAfter(1);
      expect(replay.map((e) => e.seq), orderedEquals([2, 3]));
    });

    test('never emits reasoning content', () async {
      var current = _runtime();
      final poller = RunEventPoller(() async => current);
      await poller.poll();
      current = _runtime(status: 'paused', notesCount: 1);
      await poller.poll();
      for (final e in poller.events) {
        expect(e.summary.toLowerCase(), isNot(contains('reasoning')));
        expect(e.summary.toLowerCase(), isNot(contains('thinking')));
      }
    });
  });

  group('run_service (runs endpoints)', () {
    test('parses fixed fields and keeps unknown summary keys', () {
      final run = AgentRunRecord.fromJson({
        'run_id': 'r1',
        'agent_id': 'a1',
        'goal': 'do thing',
        'status': 'completed',
        'turn_count': 3,
        'final_response': 'done',
      });
      expect(run.runId, 'r1');
      expect(run.isTerminal, isTrue);
      expect(run.summary, {'turn_count': 3, 'final_response': 'done'});
    });

    test('running run is not terminal', () {
      final run = AgentRunRecord.fromJson({
        'run_id': 'r2',
        'agent_id': 'a1',
        'goal': 'g',
        'status': 'running',
      });
      expect(run.isTerminal, isFalse);
    });
  });
}
