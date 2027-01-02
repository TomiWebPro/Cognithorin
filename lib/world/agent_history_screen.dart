import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../dashboard/friendly_error.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/run_service.dart';

/// One turn of a run, rebuilt from its events and its record.
class RunTurn {
  String thinking = '';
  String reply = '';
  List<Map<String, dynamic>> actions = const [];
}

/// Puts a run's events and its stored command results side by side, per turn.
List<RunTurn> runTurns(
  List<Map<String, dynamic>> events,
  List<dynamic> recordTurns,
) {
  final turns = <RunTurn>[];
  RunTurn current() =>
      turns.isEmpty ? (turns..add(RunTurn())).last : turns.last;
  for (final event in events) {
    final data = event['data'];
    final text = data is Map ? data['text'] as String? ?? '' : '';
    switch (event['type']) {
      case 'turn_started':
        turns.add(RunTurn());
      case 'reasoning_delta':
        current().thinking += text;
      case 'content_delta':
        current().reply += text;
    }
  }
  for (var i = 0; i < recordTurns.length; i++) {
    final record = recordTurns[i];
    if (record is! Map) continue;
    while (turns.length <= i) {
      turns.add(RunTurn());
    }
    final results = record['command_results'];
    if (results is List) {
      turns[i].actions = results.whereType<Map<String, dynamic>>().toList();
    }
    if (turns[i].reply.isEmpty) {
      turns[i].reply = record['response'] as String? ?? '';
    }
  }
  return turns;
}

/// Everything the backend kept about what an agent did.
class AgentHistoryScreen extends StatefulWidget {
  final ApiClient apiClient;
  final String agentId;
  final String agentName;

  const AgentHistoryScreen({
    super.key,
    required this.apiClient,
    required this.agentId,
    required this.agentName,
  });

  @override
  State<AgentHistoryScreen> createState() => _AgentHistoryScreenState();
}

class _AgentHistoryScreenState extends State<AgentHistoryScreen> {
  late Future<List<Map<String, dynamic>>> _runs = _load('run-history', 'runs');
  late Future<List<Map<String, dynamic>>> _actions = _load(
    'actions',
    'actions',
  );

  Future<List<Map<String, dynamic>>> _load(String route, String key) async {
    final id = Uri.encodeComponent(widget.agentId);
    final data = route == 'actions'
        ? await widget.apiClient.get('/agents/$id/actions')
        : await widget.apiClient.get('/agents/$id/run-history');
    return (data[key] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  void _reload() => setState(() {
    _runs = _load('run-history', 'runs');
    _actions = _load('actions', 'actions');
  });

  Widget _list(
    Future<List<Map<String, dynamic>>> future,
    String emptyText,
    Widget Function(Map<String, dynamic>) tile,
  ) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Text(friendlyFetchError(snapshot.error!)));
      }
      final items = snapshot.data;
      if (items == null) {
        return const Center(child: CircularProgressIndicator());
      }
      if (items.isEmpty) return Center(child: Text(emptyText));
      return ListView(children: [for (final item in items) tile(item)]);
    },
  );

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(tr('History of {0}', [widget.agentName])),
        actions: [
          IconButton(
            tooltip: tr('Refresh'),
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          tabs: [
            Tab(text: tr('Runs')),
            Tab(text: tr('Actions')),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _list(
            _runs,
            tr('No runs yet'),
            (run) => ListTile(
              title: Text(
                '${run['goal']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('${run['status']} · ${run['created_at']}'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RunDetailScreen(
                    apiClient: widget.apiClient,
                    agentId: widget.agentId,
                    runId: '${run['run_id']}',
                  ),
                ),
              ),
            ),
          ),
          _list(
            _actions,
            tr('No past actions'),
            (action) => ExpansionTile(
              title: Text(
                '${action['summary'] ?? action['content'] ?? ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('${action['role']} · ${action['created_at']}'),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText('${action['content'] ?? ''}'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// One run, turn by turn: what it thought, said and did.
class RunDetailScreen extends StatefulWidget {
  final ApiClient apiClient;
  final String agentId;
  final String runId;

  const RunDetailScreen({
    super.key,
    required this.apiClient,
    required this.agentId,
    required this.runId,
  });

  @override
  State<RunDetailScreen> createState() => _RunDetailScreenState();
}

class _RunDetailScreenState extends State<RunDetailScreen> {
  late final Future<(AgentRunRecord, List<RunTurn>)> _run = _load();

  Future<(AgentRunRecord, List<RunTurn>)> _load() async {
    final service = RunService(widget.apiClient);
    final record = await service.getRun(widget.agentId, widget.runId);
    final events = <Map<String, dynamic>>[];
    final client = http.Client();
    try {
      // The stream hands out one page at a time; ask until nothing new comes.
      while (true) {
        final before = events.length;
        await for (final event in service.events(
          widget.agentId,
          widget.runId,
          afterSeq: events.isEmpty ? 0 : events.last['seq'] as int,
          client: client,
          follow: false,
        )) {
          events.add(event);
        }
        if (events.length == before) break;
      }
    } finally {
      client.close();
    }
    final recordTurns = record.summary['turns'];
    return (record, runTurns(events, recordTurns is List ? recordTurns : []));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Run'))),
    body: FutureBuilder(
      future: _run,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text(friendlyFetchError(snapshot.error!)));
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final (record, turns) = data;
        final theme = Theme.of(context);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SelectableText(record.goal, style: theme.textTheme.titleMedium),
            Text(record.status),
            for (final (index, turn) in turns.indexed) ...[
              const SizedBox(height: 16),
              Text(
                tr('Turn {0}', [index + 1]),
                style: theme.textTheme.titleSmall,
              ),
              if (turn.thinking.isNotEmpty)
                ExpansionTile(
                  title: Text(tr('Thinking')),
                  initiallyExpanded: true,
                  children: [SelectableText(turn.thinking)],
                )
              else
                Text(
                  tr('No thinking was recorded for this turn.'),
                  style: theme.textTheme.bodySmall,
                ),
              if (turn.reply.isNotEmpty) SelectableText(turn.reply),
              for (final action in turn.actions)
                ExpansionTile(
                  title: Text(
                    [action['command'], action['app_id']].nonNulls.join(' · '),
                  ),
                  children: [
                    SelectableText(
                      const JsonEncoder.withIndent(
                        '  ',
                      ).convert(action['data']),
                    ),
                  ],
                ),
            ],
          ],
        );
      },
    ),
  );
}
