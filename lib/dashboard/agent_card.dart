import 'package:flutter/material.dart';
import '../reuseable_widgets/metric_chip.dart';
import '../reuseable_widgets/status_banner.dart';
import '../reuseable_widgets/status_indicator.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

class AgentCard extends StatelessWidget {
  /// The backend's status is three-valued (`active`/`paused`/`idle`). Pass the
  /// exact target status to write, not a boolean: a binary "paused" toggle
  /// collapses `idle` into the pause/active pair, so an idle agent renders a
  /// misleading "Pause" action and a single tap destroys its real status with
  /// no way to get it back from this card.
  static const _statuses = ['active', 'paused', 'idle'];

  final AgentRuntime runtime;
  final void Function(String agentId, String newStatus) onStatusChange;
  final VoidCallback onTap;
  final VoidCallback? onViewContext;

  /// Whether this agent's status-change request is still in flight. The card
  /// shows the optimistic status immediately, so without a busy affordance the
  /// tap looks finished before the backend has confirmed it (and a second tap
  /// can launch another request for the same agent).
  final bool isBusy;

  const AgentCard({
    super.key,
    required this.runtime,
    required this.onStatusChange,
    required this.onTap,
    this.onViewContext,
    this.isBusy = false,
  });

  /// The semantic meaning of a backend agent status, from the shared palette.
  ///
  /// This used to be a `_statusColor` method returning raw
  /// `Colors.green/red/orange/grey`: those literals ignored the ambient theme
  /// (failing dark mode and contrast) and only ever fed a coloured dot + a chip
  /// whose text was drawn in the same colour as its own 0.12-alpha tint. A tone
  /// keeps the same green/red/orange/grey *meaning* but resolves to the active
  /// `ColorScheme`'s guaranteed-contrast `on*Container`/`*Container` pair via
  /// [StatusToneStyle], and lets the shared [StatusChip] announce the state so
  /// it is never conveyed by colour alone (UX-REVIEW #18/#24/#26/#32/#45/#212).
  StatusTone _statusTone(String status) {
    switch (status) {
      case 'active':
        return StatusTone.success;
      case 'paused':
        return StatusTone.danger;
      case 'idle':
        return StatusTone.warning;
      default:
        return StatusTone.neutral;
    }
  }

  /// Human-readable label for a backend agent status. Shared with the agent
  /// detail dialog so it shows the same friendly value as this card's status
  /// chip instead of leaking the raw backend token (`active`/`paused`/`idle`).
  static String statusLabel(String status) {
    switch (status) {
      case 'active':
        return 'Active';
      case 'paused':
        return 'Paused';
      case 'idle':
        return 'Idle';
      default:
        return status;
    }
  }

  /// Friendly display form of a backend `provider::model` composite key.
  ///
  /// The backend stores a linked model as `<provider>::<model>` (e.g.
  /// `openai::gpt-4o-mini`) — an internal key that reads as meaningless
  /// punctuation on the primary connected screen and is announced as "openai
  /// colon colon gpt-4o-mini" by screen readers. Render it as `openai —
  /// gpt-4o-mini`, preserving the model id's exact case (model names such as
  /// `gpt-4o` are case-sensitive). A value with no `::` delimiter is returned
  /// trimmed as-is; null/empty yields a neutral placeholder. The raw string
  /// stays the stored/callback value — only the label is humanised.
  ///
  /// This mirrors `AppDisplayLabel.modelRef` (UX dept, `lib/theme/`). That
  /// shared helper is not part of this worktree yet; keeping the one wording in
  /// a single static here means the card and the detail dialog agree today and
  /// the call sites become a one-line swap to the canonical helper once the
  /// theme lands. See UX-REVIEW.md #523.
  static String modelRefLabel(String? ref) {
    final value = ref?.trim() ?? '';
    if (value.isEmpty) return '—';
    final parts = value.split('::');
    if (parts.length < 2) return value;
    return parts.join(' — ');
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case 'active':
        return Icons.play_circle_fill;
      case 'paused':
        return Icons.pause_circle;
      case 'idle':
        return Icons.schedule;
      default:
        return Icons.help_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = runtime.agent;
    final theme = Theme.of(context);
    final statusTone = _statusTone(a.status);
    final appsWarning = _noUsableAppsWarning(runtime);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // UX-REVIEW #90: the detail tap target used to be one `InkWell`
          // wrapping the *whole* card, so its semantics node also contained the
          // "View agent context" and "Change status" buttons. Screen readers
          // heard one oversized button whose label folded in every card value,
          // with two more buttons nested inside it. Scope the tap to the header
          // (name + status chip) only: the card still opens details from its
          // title, but the icon actions become independent siblings in the
          // semantics tree. Keeping the chip inside the header also keeps its
          // own "Status: ..." node, so status remains spoken on its own.
          Semantics(
            container: true,
            explicitChildNodes: true,
            button: true,
            label: 'Agent ${a.name}, ${statusLabel(a.status)}',
            onTap: onTap,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          a.name,
                          // Agent names come from the backend and are unbounded.
                          // `Expanded` constrains the width, but a single
                          // unbreakable name (no spaces) still overflows its box
                          // at narrow widths or large OS text-scaling — the same
                          // RenderFlex crash the ID line below and the detail
                          // dialog title already guard against. Ellipsise so the
                          // card can never overflow; the full name stays visible
                          // in the detail dialog opened by tapping the card.
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    // The status used to be a bare coloured dot + a chip whose
                    // text was drawn in the same colour as its own 0.12-alpha
                    // tint — unreadable in dark mode and invisible to screen
                    // readers. The shared [StatusChip] fixes all of that in one
                    // place: a guaranteed-contrast `on*Container` foreground on
                    // a `*Container` fill, a single labelled `Semantics` node
                    // that speaks "Status: <label>" (so state is never colour-
                    // only), and themed typography/spacing. `statusLabel` still
                    // returns the raw backend value for unknown statuses, so an
                    // unbreakable drift token is bounded to one ellipsised line
                    // via the max width + the chip's own `Flexible`/ellipsis.
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: StatusChip(
                        label: statusLabel(a.status),
                        tone: statusTone,
                        showDot: true,
                        semanticLabel: 'Status: ${statusLabel(a.status)}',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The agent id is an unbreakable UUID with no spaces. A bare
                // `Text` in this Column cannot wrap it, so at narrow widths or
                // large OS text-scaling it overflows the card with a RenderFlex
                // error — the same crash the detail dialog's `_detailRow` and
                // the `modelRef` line below already guard against. Bound it to
                // one line and ellipsise; the full id stays visible in the
                // detail dialog opened by tapping the card.
                Text(
                  'ID: ${a.agentId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (a.modelRef != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    // Humanise the backend's internal `provider::model` key so
                    // the primary connected card reads `openai — gpt-4o-mini`
                    // instead of leaking the delimiter (UX-REVIEW #523).
                    modelRefLabel(a.modelRef),
                    // The old raw `fontSize: 12` overrode the bodySmall token and
                    // had no line cap, so a long model key wrapped onto several
                    // lines and pushed the metrics row down (UX-REVIEW #81/#455).
                    // Inherit the themed bodySmall size and clip to one
                    // ellipsised line like the ID row above.
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                const Divider(height: 20),
                // Every value here comes from the backend: the note/diary/alarm
                // and app counts can grow large, and contextWindow can be a
                // long number. A single Row of fixed-width chips plus a trailing
                // label has no width bound, so at narrow widths or large OS
                // text-scaling it overflows with a RenderFlex error — the same
                // crash already guarded against in the connect card and the
                // dashboard/stats detail rows. Flow the chips onto a second line
                // instead of overflowing so every count stays visible.
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // These used to be hand-rolled `Row`s of a decorative icon and
                    // a bare count `Text` (#245/#274): assistive tech announced
                    // four context-free numbers ("3", "5", "2", "1/4") and never
                    // the icon's meaning. The shared [MetricChip] gives each one
                    // a single labelled semantics node ("Notes: 3", etc.) with
                    // the visuals excluded, themes the glyph/number from the
                    // ambient scheme, and ellipsises an over-long count so the
                    // Wrap can never overflow at large OS text-scaling.
                    MetricChip(
                      icon: Icons.note,
                      value: '${runtime.notesCount}',
                      semanticLabel: 'Notes: ${runtime.notesCount}',
                    ),
                    MetricChip(
                      icon: Icons.book,
                      value: '${runtime.diaryCount}',
                      semanticLabel: 'Diary entries: ${runtime.diaryCount}',
                    ),
                    MetricChip(
                      icon: Icons.alarm,
                      value: '${runtime.alarmsCount}',
                      semanticLabel: 'Alarms: ${runtime.alarmsCount}',
                    ),
                    MetricChip(
                      icon: Icons.apps,
                      value:
                          '${runtime.enabledAppsCount}/${runtime.installedAppsCount}',
                      semanticLabel:
                          'Apps enabled: ${runtime.enabledAppsCount} of ${runtime.installedAppsCount}',
                    ),
                    Text(
                      'CW: ${a.contextWindow}',
                      // `outline` is a border/divider role and fails text
                      // contrast; the raw `fontSize: 11` bypassed the bodySmall
                      // token (UX-REVIEW #81/#303). Use the surface-text role
                      // and the themed size so metadata stays legible and scales
                      // with the OS text setting.
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                // Both counts come from the backend and decide whether the
                // agent can actually do anything. The chip above shows them as
                // "enabled/installed", but a `0/N` pair is easy to skim past —
                // the old warning only covered the `0/0` case, so an agent with
                // apps installed but all of them disabled (`0/N`, N > 0) gave
                // no explanation for why it never executed commands.
                //
                // Both dead-ends used to render a hand-rolled amber container:
                // `Colors.amber.shade800` text on a 0.15-alpha amber tint ignored
                // dark mode and failed contrast, the raw `fontSize: 12` ignored
                // the text theme and OS text-scaling, the warning glyph leaked
                // into the semantics tree, and — because it was not a live
                // region — a warning that appeared after a background refresh
                // was never announced (UX-REVIEW #31/#310). The shared
                // [StatusBanner] resolves guaranteed-contrast `on*Container` /
                // `*Container` roles from the ambient scheme, speaks the message
                // once with a "Warning:" tone prefix, and uses `textTheme` /
                // [AppSpacing] tokens, so the state is never colour-only.
                if (appsWarning != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: StatusBanner(
                      message: appsWarning,
                      tone: StatusTone.warning,
                    ),
                  ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (onViewContext != null)
                      IconButton(
                        icon: const Icon(Icons.visibility_outlined),
                        tooltip: 'View agent context',
                        onPressed: onViewContext,
                      ),
                    // While the request is pending, replace the status control
                    // with a compact spinner. The status chip already shows the
                    // optimistic value, so the spinner is what tells the user
                    // the change is not confirmed yet and another tap is ignored.
                    if (isBusy)
                      Padding(
                        // UX-REVIEW #473: freeze the in-flight status spinner
                        // into a static mark under OS reduce motion instead
                        // of looping forever. The optimistic status chip beside
                        // it already conveys the pending state, so no separate
                        // progress announcement is needed.
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            value: AppMotion.resolvedProgress(context, null),
                          ),
                        ),
                      )
                    // A menu of all three real statuses replaces the old binary
                    // pause/resume IconButton. That button could only express
                    // paused/active, so an `idle` agent was told it could be
                    // paused and one tap silently overwrote idle with `paused` —
                    // a state the card could never restore. The menu shows the
                    // current status (checkmark) and lets any status, including
                    // Idle, be selected directly.
                    else
                      PopupMenuButton<String>(
                        tooltip: 'Change status (${statusLabel(a.status)})',
                        // Derive the glyph colour from the same theme tone as the
                        // chip instead of a hardcoded `Colors.green/red/orange`
                        // that ignored dark mode (#212).
                        icon: Icon(
                          _statusIcon(a.status),
                          color: statusTone.style(theme.colorScheme).dot,
                        ),
                        onSelected: (status) =>
                            onStatusChange(a.agentId, status),
                        itemBuilder: (ctx) => [
                          for (final status in _statuses)
                            PopupMenuItem<String>(
                              value: status,
                              child: Row(
                                // Menu items are measured with unbounded width
                                // (IntrinsicWidth), so no Expanded here — keep
                                // every child intrinsically sized.
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _statusIcon(status),
                                    size: 18,
                                    color: _statusTone(
                                      status,
                                    ).style(theme.colorScheme).dot,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(statusLabel(status)),
                                  if (a.status == status) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.check,
                                      size: 18,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// User-facing warning when the backend reports an agent that cannot run
  /// anything, or null when it has at least one enabled app. Both states are
  /// dead-ends for the agent (it will never execute commands) and share the
  /// card's existing amber warning composition; only the wording differs.
  String? _noUsableAppsWarning(AgentRuntime runtime) {
    if (runtime.installedAppsCount == 0) {
      return 'No apps installed — agent cannot execute commands';
    }
    if (runtime.enabledAppsCount == 0) {
      return 'All apps are disabled — agent cannot execute commands';
    }
    return null;
  }
}
