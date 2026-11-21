import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'status_indicator.dart';

/// An inline, persistent status/error/progress banner that announces itself.
///
/// Screens repeatedly hand-roll a tinted `Container` + `Icon` + `Text` for
/// connection errors, "Saving…"/"Testing…" progress, and success/warning
/// messages. Those ad-hoc banners have four recurring problems:
///
///  * they hardcode `Colors.green/red/amber/grey`, so they ignore dark mode and
///    often fail contrast (tinted surface + same-colour text);
///  * they convey state by colour/icon alone, which screen readers miss;
///  * they are not `liveRegion`s, so a *dynamic* change (e.g. 'Connecting…' →
///    'Connected', or an error appearing while monitoring) is never announced;
///  * they pin `fontSize: 13/14`, so the message ignores the text theme and the
///    OS text-scaling accessibility setting.
///
/// [StatusBanner] fixes all four in one place: guaranteed-contrast
/// foreground/container pairs from [StatusToneStyle], a single labelled
/// [Semantics] live region (visuals excluded, so the message is spoken exactly
/// once), `textTheme` typography, [AppSpacing] tokens, a full-width soft-wrapping
/// message, and an optional leading tone icon or in-flight spinner.
///
/// It complements the other shared feedback widgets: [AppSnackBar] is for
/// one-shot toast feedback, `ErrorWithRetry` is for a full error state with a
/// retry action, and [StatusBanner] is for the persistent inline message that
/// stays on screen and changes with the current state.
class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.message,
    this.tone = StatusTone.info,
    this.icon,
    this.busy = false,
    this.showIcon = true,
    this.semanticLabel,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.xs,
    ),
  });

  /// The visible message, e.g. 'Could not reach 192.168.0.10:4464' or
  /// 'Saving…'. Changing it updates the live region and announces the change.
  final String message;

  /// The semantic role of the message; drives the themed colours, default icon
  /// and the tone prefix of the announcement.
  final StatusTone tone;

  /// Optional leading icon. Overrides the tone's default icon. Ignored while
  /// [busy] is true (the spinner takes the leading slot).
  final IconData? icon;

  /// When true, shows a themed in-flight spinner in place of the leading icon.
  /// The spinner is excluded from the semantics tree; [message] remains the
  /// single announcement.
  final bool busy;

  /// Whether to show a leading icon (the explicit [icon] or the tone default).
  /// Set false for a text-only banner. Defaults to true.
  final bool showIcon;

  /// Overrides the default `'<Tone>: <message>'` announcement when a screen
  /// needs more precise wording (e.g. `Connection error: <detail>`).
  final String? semanticLabel;

  /// Padding around the banner. Defaults to the standard card gutter and the
  /// tight vertical rhythm from [AppSpacing].
  final EdgeInsetsGeometry padding;

  IconData? get _defaultIcon => switch (tone) {
    StatusTone.success => Icons.check_circle_outline,
    StatusTone.warning => Icons.warning_amber_rounded,
    StatusTone.danger => Icons.error_outline,
    StatusTone.info => Icons.info_outline,
    StatusTone.neutral => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = tone.style(theme.colorScheme);
    final leadingIcon = icon ?? _defaultIcon;
    final hasLeading = busy || (showIcon && leadingIcon != null);

    return Semantics(
      container: true,
      liveRegion: true,
      label: semanticLabel ?? '${tone.announcedTone}: $message',
      child: ExcludeSemantics(
        child: Container(
          width: double.infinity,
          padding: padding,
          decoration: BoxDecoration(
            color: style.container,
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (busy)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    // Apply the shared motion-accessibility policy: freeze the
                    // indeterminate spinner into a static mark under
                    // reduce-motion, like every other shared progress control.
                    value: AppMotion.resolvedProgress(context, null),
                    strokeWidth: 2,
                    color: style.foreground,
                    backgroundColor: style.foreground.withValues(alpha: 0.25),
                  ),
                )
              else if (showIcon && leadingIcon != null)
                Icon(leadingIcon, size: 18, color: style.foreground),
              if (hasLeading) const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  message,
                  // Banners carry dynamic backend text — often an unbreakable
                  // URL or host:port. With the default `TextOverflow.clip` a
                  // single token wider than the banner's box paints outside
                  // its tinted, rounded surface (no clip is applied because a
                  // soft-wrapped paragraph reports no width overflow), so at a
                  // narrow width / large OS text scale the most important part
                  // of an error bleeds off-screen. Ellipsise the visual copy;
                  // the full message stays the one spoken live-region label
                  // above, and multi-word messages still wrap normally.
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: style.foreground,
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
