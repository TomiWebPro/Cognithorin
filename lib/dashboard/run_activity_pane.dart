import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/run_service.dart';
import 'error_copy.dart';

/// Live run activity for the currently selected agent.
class RunActivityPane extends StatefulWidget {
  final ApiClient apiClient;
  final String agentId;

  const RunActivityPane({
    super.key,
    required this.apiClient,
    required this.agentId,
  });

  @override
  State<RunActivityPane> createState() => _RunActivityPaneState();
}

class _RunActivityPaneState extends State<RunActivityPane> {
  static final _buttonStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(44, 44)),
  );
  final TextEditingController _goalController = TextEditingController();
  AgentRunRecord? _activeRun;
  late final RunService _runService;
  Timer? _runCheck;
  http.Client? _runStreamClient;
  String? _observedRunId;
  int _runCursor = 0;
  int _visibleRunEvents = 6;
  bool _replayedTerminalRun = false;
  final List<Map<String, dynamic>> _runEvents = [];
  String? _runObservationError;
  bool _startingRun = false;
  bool _showGoalForm = false;
  String? _runError;

  @override
  void initState() {
    super.initState();
    _runService = RunService(widget.apiClient);
    unawaited(_observeRun());
  }

  @override
  void dispose() {
    _runCheck?.cancel();
    _runStreamClient?.close();
    _goalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _liveLaneCard(Theme.of(context));

  Widget _liveLaneCard(ThemeData theme) {
    final run = _activeRun;
    final isRunning = run != null && !run.isTerminal;
    final status = run == null
        ? tr('No run yet')
        : switch (run.status) {
            'running' when run.cancelRequested => tr('Stopping'),
            'running' => tr('Running'),
            'completed' => tr('Completed'),
            'cancelled' => tr('Cancelled'),
            'failed' => tr('Failed'),
            'timeout' => tr('Timed out'),
            'budget' => tr('Token budget reached'),
            'max_turns' => tr('Turn limit reached'),
            _ => run.status.replaceAll('_', ' '),
          };
    final colors = theme.colorScheme;
    final failed = run?.status == 'failed' || run?.status == 'timeout';
    final statusBackground = failed
        ? colors.errorContainer
        : isRunning
        ? colors.primaryContainer
        : colors.surfaceContainerHigh;
    final statusForeground = failed
        ? colors.onErrorContainer
        : isRunning
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    return _RunSection(
      icon: Icons.sensors,
      title: tr('Run activity'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: statusBackground,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        status,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: statusForeground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (run != null && run.goal.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(run.goal, style: theme.textTheme.titleMedium),
                  ],
                  if (run?.error case final String error
                      when error.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      error,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ],
                  if (isRunning) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: run.cancelRequested ? null : _cancelRun,
                      icon: const Icon(Icons.stop, size: 18),
                      label: Text(
                        run.cancelRequested
                            ? tr('Cancellation requested')
                            : tr('Cancel run'),
                      ),
                      style: _buttonStyle,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_runObservationError != null) ...[
            const SizedBox(height: 10),
            ErrorWithRetry(
              message: _runObservationError!,
              onRetry: _restartRunObservation,
            ),
          ],
          if (_runEvents.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(tr('Timeline'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final event in _runEvents.reversed.take(_visibleRunEvents))
              _runEventTile(theme, event),
            if (_visibleRunEvents < _runEvents.length)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _visibleRunEvents += 12),
                  icon: const Icon(Icons.expand_more),
                  label: Text(
                    tr('Show older events ({0})', [_runEvents.length - _visibleRunEvents]),
                  ),
                ),
              ),
          ] else if (isRunning && _runObservationError == null) ...[
            const SizedBox(height: 10),
            Text(tr('Waiting for the first run event.')),
          ],
          if (!isRunning && !_showGoalForm)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showGoalForm = true),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(tr('Run a goal')),
                style: _buttonStyle,
              ),
            ),
          if (!isRunning && _showGoalForm) ...[
            const SizedBox(height: 14),
            if (_runError != null) ...[
              Text(
                _runError!,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _goalController,
              enabled: !_startingRun,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: tr('Goal for this agent'),
                hintText: tr('Summarise the open tabs'),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _startingRun ? null : _startRun,
                icon: _startingRun
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow, size: 18),
                label: Text(_startingRun ? tr('Starting…') : tr('Start run')),
                style: _buttonStyle,
              ),
            ),
          ],
          if (isRunning && _runError != null)
            Text(
              _runError!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
        ],
      ),
    );
  }

  Widget _runEventTile(ThemeData theme, Map<String, dynamic> event) {
    final data = event['data'] is Map<String, dynamic>
        ? event['data'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final type = event['type'];
    final (label, icon) = switch (type) {
      'run_started' => (tr('Run started'), Icons.play_circle_outline),
      'run_ended' => (tr('Run ended'), Icons.flag_outlined),
      'turn_started' => (tr('Turn started'), Icons.arrow_forward),
      'turn_ended' => (tr('Turn ended'), Icons.check_circle_outline),
      'inference_started' => (tr('Inference started'), Icons.psychology_outlined),
      'inference_finished' => (tr('Inference finished'), Icons.psychology_outlined),
      'tool_finished' => (tr('Tool finished'), Icons.build_outlined),
      'cancelled' => (tr('Run cancelled'), Icons.stop_circle_outlined),
      'error' => (tr('Run error'), Icons.error_outline),
      _ => (
        type?.toString().replaceAll('_', ' ') ?? tr('Run event'),
        Icons.circle_outlined,
      ),
    };
    final timestamp = event['ts'];
    final details = <String>[
      if (timestamp is num && timestamp.isFinite)
        _clockTime(
          DateTime.fromMillisecondsSinceEpoch(
            (timestamp * 1000).round(),
            isUtc: true,
          ).toIso8601String(),
        ),
      if (data['turn'] case final int turn) tr('Turn {0}', [turn]),
      for (final key in ['provider', 'model', 'app_id', 'status'])
        if (data[key] case final String value when value.isNotEmpty)
          value.replaceAll('_', ' '),
      if (data['output_tokens'] case final int tokens) tr('{0} output tokens', [tokens]),
      if (data['ok'] == false) tr('Failed'),
    ];
    return ExpansionTile(
      key: ValueKey(event['seq']),
      dense: true,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(left: 12, right: 12, bottom: 10),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      leading: Icon(
        icon,
        size: 20,
        color: type == 'error' || data['ok'] == false
            ? theme.colorScheme.error
            : theme.colorScheme.primary,
      ),
      title: Text(label),
      subtitle: details.isEmpty ? null : Text(details.join(' · ')),
      children: [
        SelectableText(
          '#${event['seq']}\n${const JsonEncoder.withIndent('  ').convert(data)}',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  static String _clockTime(String value) {
    final local = DateTime.parse(value).toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '$hour:$minute:$second';
  }

  Future<void> _observeRun() async {
    if (!mounted || _runStreamClient != null) return;
    final client = http.Client();
    _runStreamClient = client;
    final agentId = widget.agentId;
    try {
      final run = await _runService.latestRun(agentId);
      if (!mounted || _runStreamClient != client) return;
      if (run != null) {
        setState(() {
          _activeRun = run;
          _runObservationError = null;
          if (_observedRunId != run.runId) {
            _observedRunId = run.runId;
            _runCursor = 0;
            _visibleRunEvents = 6;
            _runEvents.clear();
            _replayedTerminalRun = false;
          }
        });
        if (!_replayedTerminalRun) {
          await for (final event in _runService.events(
            agentId,
            run.runId,
            afterSeq: _runCursor,
            client: client,
          )) {
            if (!mounted || _runStreamClient != client) return;
            final seq = event['seq'];
            if (event['v'] != 1 ||
                seq is! int ||
                seq <= _runCursor ||
                event['run_id'] != run.runId ||
                event['agent_id'] != agentId) {
              continue;
            }
            setState(() {
              _runCursor = seq;
              _runEvents.add(event);
              if (_runEvents.length > 1000) _runEvents.removeAt(0);
            });
          }
          if (mounted && _runStreamClient == client && run.isTerminal) {
            _replayedTerminalRun = true;
          }
        }
      } else {
        setState(() {
          _runObservationError = null;
          _activeRun = null;
        });
      }
    } catch (error) {
      if (mounted && _runStreamClient == client) {
        setState(
          () => _runObservationError = humanErrorCopy(
            error,
            context: tr('Run activity'),
          ),
        );
      }
    } finally {
      client.close();
      if (mounted && _runStreamClient == client) {
        _runStreamClient = null;
        _runCheck?.cancel();
        _runCheck = Timer(const Duration(seconds: 2), _observeRun);
      }
    }
  }

  void _restartRunObservation() {
    _runCheck?.cancel();
    _runStreamClient?.close();
    _runStreamClient = null;
    unawaited(_observeRun());
  }

  Future<void> _startRun() async {
    if (_startingRun || (_activeRun != null && !_activeRun!.isTerminal)) return;
    final goal = _goalController.text.trim();
    if (goal.isEmpty) {
      setState(() => _runError = tr('Enter a goal for the agent to run.'));
      return;
    }
    setState(() {
      _startingRun = true;
      _runError = null;
    });
    try {
      final run = await _runService.startRun(widget.agentId, goal: goal);
      if (!mounted) return;
      setState(() {
        _activeRun = run;
        _showGoalForm = false;
      });
      _restartRunObservation();
    } catch (e) {
      if (!mounted) return;
      setState(() => _runError = humanErrorCopy(e, context: 'Agent run'));
    } finally {
      if (mounted) setState(() => _startingRun = false);
    }
  }

  Future<void> _cancelRun() async {
    final run = _activeRun;
    if (run == null || run.isTerminal) return;
    try {
      final cancelled = await RunService(
        widget.apiClient,
      ).cancelRun(widget.agentId, run.runId);
      if (!mounted) return;
      if (_activeRun?.runId == run.runId && !_activeRun!.isTerminal) {
        setState(() => _activeRun = cancelled);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _runError = humanErrorCopy(e, context: 'Cancel run'));
    }
  }
}

class _RunSection extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget child;

  const _RunSection({
    required this.icon,
    required this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}
