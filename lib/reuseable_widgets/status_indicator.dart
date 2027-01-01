import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// The semantic meaning carried by a status indicator.
///
/// Mapping a raw status string (e.g. `active`/`paused`/`idle`) onto one of these
/// tones is the owning screen's job. This enum only describes the *semantic*
/// role, so every screen that shows a connected/paused/error state gets the
/// same theme-aware colours and the same screen-reader announcement.
enum StatusTone { success, warning, danger, info, neutral }

/// Theme-aware colours and announcement wording for each [StatusTone].
///
/// Public so other shared widgets (e.g. `ResultDialog`) can derive the same
/// guaranteed-contrast colours and the same non-colour announcement from a
/// tone, keeping one source of truth across the design system.
extension StatusToneStyle on StatusTone {
  /// A short word prefixed to the announcement so assistive technology can
  /// tell a success from an error without relying on colour.
  String get announcedTone => switch (this) {
        StatusTone.success => tr('Success'),
        StatusTone.warning => tr('Warning'),
        StatusTone.danger => tr('Error'),
        StatusTone.info => tr('Info'),
        StatusTone.neutral => tr('Status'),
      };

  /// Contrasting foreground/container pairs from the ambient [ColorScheme].
  ///
  /// `foreground` is an `on*Container` role, so it is guaranteed to contrast
  /// with `container` in both light and dark themes — unlike the old pattern of
  /// tinting a surface with `statusColor.withValues(alpha: 0.12)` and then
  /// drawing the text in that same colour. `dot` is the mid-tone semantic
  /// colour, intended for a standalone dot drawn directly on a surface.
  ({Color foreground, Color container, Color dot}) style(ColorScheme colors) =>
      switch (this) {
        StatusTone.success => (
            foreground: colors.onSuccessContainer,
            container: colors.successContainer,
            dot: colors.success,
          ),
        StatusTone.warning => (
            foreground: colors.onWarningContainer,
            container: colors.warningContainer,
            dot: colors.warning,
          ),
        StatusTone.danger => (
            foreground: colors.onDangerContainer,
            container: colors.dangerContainer,
            dot: colors.danger,
          ),
        StatusTone.info => (
            foreground: colors.onInfoContainer,
            container: colors.infoContainer,
            dot: colors.info,
          ),
        StatusTone.neutral => (
            foreground: colors.onSurfaceVariant,
            container: colors.surfaceContainerHighest,
            dot: colors.outline,
          ),
      };
}

/// A compact, themed status chip.
///
/// Use this anywhere a status was previously shown as a tinted `Container`
/// with same-colour text (which failed contrast, ignored dark mode and was
/// meaningless to screen readers). The visible label is backed by a single
/// `Semantics` node that also announces the [tone], so the state is never
/// conveyed by colour alone. The visual children are excluded from the
/// semantics tree to avoid a duplicate read-out — the same pattern used by
/// `AppSnackBar`, `EmptyState` and `ErrorWithRetry`.
class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
    this.icon,
    this.showDot = false,
    this.semanticLabel,
  });

  /// The visible text, e.g. 'Active' or 'Connected'.
  final String label;

  final StatusTone tone;

  /// Optional leading icon. Takes precedence over [showDot] when both are set.
  final IconData? icon;

  /// Whether to lead with a small coloured dot (for dot+label status rows).
  final bool showDot;

  /// Overrides the default tone-prefixed announcement (for example
  /// `Success: Active`) when a screen needs more precise wording.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = tone.style(theme.colorScheme);

    return Semantics(
      container: true,
      label: semanticLabel ?? '${tone.announcedTone}: $label',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: style.container,
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: style.foreground),
                const SizedBox(width: AppSpacing.xxs),
              ] else if (showDot) ...[
                // Use the guaranteed-contrasting `on*Container` colour for a
                // dot drawn on the tinted container.
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: style.foreground,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppSpacing.xxs),
              ],
              // A status label can be long (e.g. "Connection error"). Keep it
              // inside a narrow chip at large OS text-scaling / on a small
              // screen by letting it shrink and ellipsise instead of throwing
              // a RenderFlex overflow. The full string stays the single
              // labelled Semantics node above, so sighted and spoken text do
              // not drift apart — only the visual copy is truncated.
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: style.foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small coloured status dot for rows that previously showed a bare dot.
///
/// A dot carries no meaning for assistive technology, so [semanticLabel] is
/// required (e.g. `'Status: Active'`). The dot is themed from the ambient
/// [ColorScheme] and hidden from the semantics tree under one labelled node.
class StatusDot extends StatelessWidget {
  const StatusDot({
    super.key,
    required this.semanticLabel,
    this.tone = StatusTone.neutral,
    this.size = 10,
  });

  /// What this dot means, e.g. 'Status: Active'.
  final String semanticLabel;

  final StatusTone tone;

  /// Diameter in logical pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = tone.style(Theme.of(context).colorScheme);
    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: style.dot,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}
