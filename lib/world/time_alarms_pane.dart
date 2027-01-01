import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

/// A read-only "Time & Alarms" pane for the Agent World.
///
/// It renders two backend facts the core world needs and that the status pane
/// only reports as a count:
///
/// * the simulated clock mapping (`GET /time/config`, parsed into [TimeConfig]
///   by `TimeService`), and
/// * the agent's owner-scoped alarms (`GET /agents/{agent_id}/alarms`, parsed
///   into [AlarmRecord] by `AlarmService`).
///
/// Both are plain snapshots. This pane never ticks a clock, fires/creates or
/// cancels an alarm, or derives an "agent now" value the backend did not send:
/// every displayed value comes from a typed service backed by `ApiClient`.
/// There are no controls here — the world remains an observer, not a scheduler.
class TimeAlarmsPane extends StatelessWidget {
  final TimeConfig? timeConfig;
  final bool timeLoading;
  final String? timeError;
  final VoidCallback onRetryTime;

  final List<AlarmRecord> alarms;
  final bool alarmsLoading;
  final String? alarmsError;
  final VoidCallback onRetryAlarms;

  const TimeAlarmsPane({
    super.key,
    required this.timeConfig,
    required this.timeLoading,
    required this.timeError,
    required this.onRetryTime,
    required this.alarms,
    required this.alarmsLoading,
    required this.alarmsError,
    required this.onRetryAlarms,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: tr('Time and alarms pane, read only'),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.schedule,
                      size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Time & Alarms'),
                            style: theme.textTheme.titleSmall),
                        Text(
                          tr('Simulated clock and owner-scoped alarms'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _PaneSection(
                label: tr('Simulated clock'),
                loading: timeLoading,
                loadingLabel: tr('Loading simulated clock…'),
                error: timeError,
                onRetry: onRetryTime,
                isEmpty: timeConfig == null,
                emptyTitle: tr('No clock configuration'),
                emptyMessage: tr('The backend has not reported a time mapping.'),
                emptyIcon: Icons.schedule_outlined,
                rows: timeConfig == null
                    ? const <Widget>[]
                    : _clockRows(timeConfig!),
              ),
              const SizedBox(height: AppSpacing.md),
              _PaneSection(
                label: tr('Alarms'),
                loading: alarmsLoading,
                loadingLabel: tr('Loading alarms…'),
                error: alarmsError,
                onRetry: onRetryAlarms,
                isEmpty: alarms.isEmpty,
                emptyTitle: tr('No alarms'),
                emptyMessage: tr('The agent has no scheduled alarms.'),
                emptyIcon: Icons.alarm_off_outlined,
                rows: alarms.map(_AlarmRow.new).toList(growable: false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The clock config is a mapping of two epochs plus a rate. Render exactly
  /// those backend fields; do not compute a live "agent time" from them.
  List<Widget> _clockRows(TimeConfig config) => <Widget>[
        _ValueRow(
          label: tr('Real epoch'),
          value: AppTimeFormat.serverTime(config.realEpoch),
        ),
        _ValueRow(
          label: tr('Agent epoch'),
          value: AppTimeFormat.serverTime(config.agentEpoch),
        ),
        _ValueRow(label: tr('Time rate'), value: _rateLabel(config.ratio)),
      ];

  static String _rateLabel(double ratio) {
    final number = ratio == ratio.roundToDouble()
        ? ratio.toStringAsFixed(0)
        : ratio.toString();
    return tr('{0}× real time', [number]);
  }
}

/// Shared loading/error/empty/data switch for one section of the pane.
class _PaneSection extends StatelessWidget {
  final String label;
  final bool loading;
  final String loadingLabel;
  final String? error;
  final VoidCallback onRetry;
  final bool isEmpty;
  final String emptyTitle;
  final String emptyMessage;
  final IconData emptyIcon;
  final List<Widget> rows;

  const _PaneSection({
    required this.label,
    required this.loading,
    required this.loadingLabel,
    required this.error,
    required this.onRetry,
    required this.isEmpty,
    required this.emptyTitle,
    required this.emptyMessage,
    required this.emptyIcon,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: theme.textTheme.labelLarge),
        const SizedBox(height: AppSpacing.xs),
        if (loading)
          LoadingIndicator.small(label: loadingLabel)
        else if (error != null)
          ErrorWithRetry(message: error!, onRetry: onRetry)
        else if (isEmpty)
          EmptyState(
            title: emptyTitle,
            message: emptyMessage,
            icon: emptyIcon,
          )
        else
          ...rows,
      ],
    );
  }
}

class _ValueRow extends StatelessWidget {
  final String label;
  final String value;

  const _ValueRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: '$label: $value',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 108,
              child: Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
          ],
        ),
      ),
    );
  }
}

/// Read-only alarm row. The backend supplies id, time, time type and message;
/// there is no cancel control and no locally computed countdown.
class _AlarmRow extends StatelessWidget {
  final AlarmRecord alarm;

  const _AlarmRow(this.alarm);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message =
        alarm.message.trim().isEmpty ? tr('Alarm (no message)') : alarm.message;
    final state = alarm.triggered ? tr('Triggered') : tr('Scheduled');
    return Semantics(
      container: true,
      label: tr('Alarm {0} at {1}, {2} time, {3}, read only', [message, AppTimeFormat.serverTime(alarm.alarmTime), tr(alarm.timeType), state]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(Icons.alarm, size: 18, color: theme.colorScheme.primary),
        ),
        title: Text(message, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          tr('{0}  ·  {1} time  ·  {2}', [AppTimeFormat.serverTime(alarm.alarmTime), tr(alarm.timeType), state]),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
