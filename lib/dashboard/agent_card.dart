import 'package:flutter/material.dart';
import '../services/api_service/models.dart';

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

  Color _statusColor(String status) {
    switch (status) {
      case 'active':
        return Colors.green;
      case 'paused':
        return Colors.red;
      case 'idle':
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  /// Text colour for the status pill. The saturated [Colors.green] used for
  /// the dot only reaches ~2.3:1 against the pale pill fill, so the label was
  /// the least readable copy on the card even though it names the agent's
  /// actual state. Use a darker variant in light mode (and a lighter one in
  /// dark mode) that stays above the 4.5:1 normal-text threshold while the dot
  /// keeps the familiar status hue.
  Color _statusTextColor(String status, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    switch (status) {
      case 'active':
        return isDark ? const Color(0xFFA5D6A7) : const Color(0xFF1B5E20);
      case 'paused':
        return isDark ? const Color(0xFFEF9A9A) : const Color(0xFFB71C1C);
      case 'idle':
        return isDark ? const Color(0xFFFFCC80) : const Color(0xFF8A4B00);
      default:
        return isDark ? const Color(0xFFE0E0E0) : const Color(0xFF424242);
    }
  }

  String _statusLabel(String status) {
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
    final statusColor = _statusColor(a.status);
    final isDark = theme.brightness == Brightness.dark;
    // At phone widths the three footer actions no longer fit on one line, so
    // the status chip dropped alone onto a second row with a large gap and
    // read as a separate section rather than the third action (VUX46 §7).
    // Below a 376 px viewport the trigger keeps its name but drops the leading
    // status glyph: the caret + label still fit on the row, whereas
    // glyph + label does not (VUX54 §5 saw only a play circle and a caret and
    // nothing saying what the menu changes). The header pill above repeats the
    // status hue, and the trigger keeps its "Change status (…)" tooltip + menu.
    final width = MediaQuery.sizeOf(context).width;
    final compactStatus = width < 376;
    // At 320 px the footer's three actions measured 113.6 + 91.0 + 62.5 CSS px
    // (with the status glyph already dropped) plus two 8 px gutters: 283 px
    // against the card's 256 px content box, so the status trigger was forced
    // onto a second row of its own and read as a separate section rather than
    // the third action. Below 348 px — the width at which that row stops
    // fitting — tighten the gutters to 4 px and each label's horizontal
    // padding to 4 px, which leaves the same 8 px inert gap between labels and
    // keeps all three 44 px-high targets on one line at 320 without shortening
    // any label. Above 348 px the footer is unchanged.
    final tightFooter = width < 348;
    final actionPadding =
        EdgeInsets.symmetric(horizontal: tightFooter ? 4 : 8);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        // The theme's default hover overlay painted a grey veil over the whole
        // card (fill #F8F1FA → #EEE8F0, and #DAD4DC on an expanded apps row),
        // which reads "unavailable" rather than "clickable" and dimmed the
        // status colours with it (UX-REVIEW §11). Use the accent hue at a low
        // alpha so hovering lifts the surface instead of greying it out, and
        // keep colour-coded chips recognisable.
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return theme.colorScheme.primary.withValues(alpha: 0.10);
          }
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused)) {
            return theme.colorScheme.primary.withValues(alpha: 0.04);
          }
          return null;
        }),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      a.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _statusLabel(a.status),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _statusTextColor(a.status, theme.brightness),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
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
                  a.modelRef!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontSize: 12,
                  ),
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
              // Each count carries its noun. The old row was a set of bare
              // glyphs plus `1 1 0 0/0`: a reader could not tell whether `1`
              // meant notes, diary entries, alarms or tabs, so the state was
              // technically present but not observable. The tooltip keeps the
              // longer explanation (and the enabled/installed order) available
              // without widening the row.
              Wrap(
                spacing: 14,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _statChip(theme, Icons.note_outlined, 'Notes',
                      '${runtime.notesCount}', 'Notes saved for this agent'),
                  _statChip(theme, Icons.book_outlined, 'Diary',
                      '${runtime.diaryCount}', 'Diary entries for this agent'),
                  _statChip(theme, Icons.alarm, 'Alarms',
                      '${runtime.alarmsCount}', 'Active alarms for this agent'),
                  // Apps and Context are both per-agent capacity facts and
                  // together are narrower than the first three counts. Keeping
                  // them in one Row makes the wrap happen between the two
                  // logical groups; ungrouped, `Context 4096` dropped onto a
                  // line by itself at 390 px and read as an unrelated fact
                  // (VUX15-09).
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _statChip(theme, Icons.apps, 'Apps',
                          '${runtime.enabledAppsCount}/${runtime.installedAppsCount}',
                          'Enabled of installed apps for this agent'),
                      const SizedBox(width: 14),
                      _statChip(theme, Icons.data_usage, 'Context',
                          '${a.contextWindow}', 'Context window (tokens)'),
                    ],
                  ),
                ],
              ),
              if (runtime.installedAppsCount == 0)
                // Warning palette is explicit rather than a light transparent
                // amber: the previous `amber` text on a 15 % amber fill was
                // 1.94:1, the weakest copy on the screen, on the one line that
                // says the agent cannot run commands. These pairs measure
                // ~6.8:1 (light) / ~9.3:1 (dark).
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF3A2E12) : const Color(0xFFFFF4D6),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF8A6D1F)
                          : const Color(0xFFE0A800),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: isDark
                            ? const Color(0xFFFFD180)
                            : const Color(0xFF7A4A00),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          // Say the scope out loud: Settings › Apps lists the
                          // backend catalog, not this agent's installations,
                          // and the old copy read as if the catalog were empty
                          // too. The old sentence was 108 characters, which at
                          // 360 px left the third line holding only "Apps."
                          // (VUX48 §8). The card already sits on one agent, so
                          // dropping "for this agent" fits the same warning and
                          // its destination in two lines at 360, 390 and 1440.
                          'No apps installed — this agent cannot execute commands. Install apps in Settings › Apps.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            color: isDark
                                ? const Color(0xFFFFD180)
                                : const Color(0xFF7A4A00),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              // Every footer action carries a visible label. The old row ended
              // in two unlabelled glyphs — an eye and a status dot that read as
              // `+` at 1440 px and `▶` at 390 px — while only "Open world" was
              // named, so the two other controls were indistinguishable on a
              // touch screen and one of them had two different meanings
              // depending on the width. `Wrap` keeps the labels from squeezing
              // at 390 px or with large OS text scaling: the row flows onto a
              // second line instead of overflowing.
              Wrap(
                // `Open world` ended at x 146 and `Context` began at 150: a
                // 4 px gutter between two controls that open different
                // surfaces, so a near-miss landed on the wrong one (VUX43 §7).
                // 8 px keeps the footer on one line at 390 px while making the
                // gap a deliberate margin rather than shared padding. Below
                // 348 px the 4 px label padding on both sides supplies that
                // same inert gap without spending 8 px of the card's width.
                spacing: tightFooter ? 0 : 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: onTap,
                    icon: const Icon(Icons.arrow_forward, size: 18),
                    label: const Text('Open world'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 44),
                      // The 44 px minimum alone still painted a 36 px pill:
                      // adaptivePlatformDensity is compact on web and shaves
                      // 8 px. Pin it so the target is 44 px (VUX41 §7).
                      visualDensity: VisualDensity.standard,
                      padding: actionPadding,
                    ),
                  ),
                  if (onViewContext != null)
                    TextButton.icon(
                      icon: const Icon(Icons.visibility_outlined, size: 18),
                      label: const Text('Context'),
                      onPressed: onViewContext,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        visualDensity: VisualDensity.standard,
                        padding: actionPadding,
                      ),
                    ),
                  // While the request is pending, replace the status control
                  // with a compact spinner. The status chip already shows the
                  // optimistic value, so the spinner is what tells the user
                  // the change is not confirmed yet and another tap is ignored.
                  if (isBusy)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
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
                    Tooltip(
                      message: 'Change status (${_statusLabel(a.status)})',
                      child: PopupMenuButton<String>(
                        tooltip: '',
                        padding: EdgeInsets.zero,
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
                                    color: _statusColor(status),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(_statusLabel(status)),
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
                        // The trigger names the state it changes, so the glyph
                        // is no longer the only thing identifying this control.
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 44),
                          padding: const EdgeInsets.only(left: 4, right: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!compactStatus) ...[
                                Icon(_statusIcon(a.status),
                                    size: 18, color: statusColor),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                _statusLabel(a.status),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: _statusTextColor(
                                      a.status, theme.brightness),
                                ),
                              ),
                              Icon(
                                Icons.arrow_drop_down,
                                size: 18,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statChip(ThemeData theme, IconData icon, String noun, String value,
      String tooltip) {
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$noun ',
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
                TextSpan(
                  text: value,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}
