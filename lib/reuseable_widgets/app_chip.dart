import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'status_indicator.dart';

/// A themed, accessible action chip (the "button-like" chip).
///
/// Screens repeatedly hand-roll `ActionChip`s with the same defects surfaced by
/// the audits — the six agent action chips (CW / Past Actions / Primary /
/// Backup / Diary / Delete) in `agents_tab` are the canonical example:
///
///  * the label uses a raw `fontSize: 12` instead of a `textTheme` token, so it
///    ignores the theme and the OS text-scaling setting (pass-7 #160);
///  * the Material 3 default chip height is ~32dp, well below the 48dp minimum
///    touch target, and the actions sit in a tight `Wrap` (pass-7 #160);
///  * the destructive "Delete" chip is styled identically to the benign chips,
///    is tinted with hardcoded colours and is not announced distinctly, making
///    an accidental destructive tap easy (pass-4 #94);
///  * icon-only / colour-coded affordances carry no accessible name.
///
/// [AppActionChip] fixes all of these in one place:
///
///  * a [ConstrainedBox] guarantees a >= 48dp target in both dimensions;
///  * typography is a `textTheme.labelLarge` token and spacing uses [AppSpacing];
///  * colours come from the ambient [ColorScheme]; pass a [tone] (e.g.
///    [StatusTone.danger] for "Delete") for a guaranteed-contrast tinted chip.
///    A cautionary tone ([StatusTone.danger] / [StatusTone.warning]) also
///    speaks a "Warning" cue so a destructive action is never conveyed by
///    colour alone; decorative tones keep the bare action name
///    (see [_actionToneCue]);
///  * one labelled `Semantics(button: true)` node is the chip's accessible name
///    ([semanticLabel], defaulting to the visible [label]); the icon and text
///    are excluded so nothing is announced twice, and a null [onPressed] yields
///    a visually muted, disabled chip whose optional [disabledHint] is spoken.
///    At least one of [label]/[semanticLabel] must be non-empty, and a
///    present-but-empty override is ignored: a chip can never render as an
///    unnamed button (the same contract `InlineActionButton`/`AppIconButton`
///    enforce — WCAG 4.1.2).
///
/// Pass a null [onPressed] for a disabled action. This is a compact inline
/// action, not a primary call-to-action — use `LoadingButton` for busy
/// Save/Add style buttons. Per-screen adoption remains with each owning dept.
class AppActionChip extends StatelessWidget {
  const AppActionChip({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.tone,
    this.semanticLabel,
    this.disabledHint,
  }) : assert(
          label != '' || (semanticLabel != null && semanticLabel != ''),
          'Provide a non-empty label or semanticLabel so the chip has an '
          'accessible name',
        );

  /// The visible text, e.g. 'CW' or 'Delete'.
  final String label;

  /// Called when the chip is tapped. Pass null to render a disabled chip.
  final VoidCallback? onPressed;

  /// Optional decorative leading icon, e.g. `Icons.delete_outline`. It is
  /// excluded from the semantics tree because [semanticLabel] / [label] name
  /// the action.
  final IconData? icon;

  /// Optional semantic role that tints the chip with a guaranteed-contrast
  /// container/foreground pair from the ambient [ColorScheme], e.g.
  /// [StatusTone.danger] for a destructive "Delete" chip. A cautionary tone
  /// also speaks a "Warning" cue; decorative tones do not alter the spoken
  /// name (see [_actionToneCue]). When omitted the chip uses the neutral,
  /// outline-toned styling.
  final StatusTone? tone;

  /// Overrides the default announcement ([semanticLabel] ?? [label]), e.g.
  /// 'Delete agent Aurora' for a screen with several agents.
  final String? semanticLabel;

  /// Optional hint exposed when the chip is disabled (null [onPressed]), e.g.
  /// 'Select an agent first', so a dead affordance explains itself to
  /// assistive technology instead of just reporting "disabled".
  final String? disabledHint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final style = tone?.style(colors);

    // Prefer the first non-empty name source. The constructor assert guarantees
    // one exists, but resolving here (rather than `semanticLabel ?? label`)
    // protects release builds where asserts are stripped: a present-but-empty
    // override can never turn this chip into an unnamed button.
    final String name =
        (semanticLabel?.isNotEmpty ?? false) ? semanticLabel! : label;

    return _ThemedChip(
      label: label,
      semanticLabel: name,
      onTap: onPressed,
      icon: icon,
      // A disabled chip is visually muted so a dead affordance is obvious at
      // a glance; colours still derive from the ambient scheme (light/dark
      // safe). Enabled chips keep their tone/contrast-safe container pair.
      backgroundColor: enabled
          ? (style?.container ?? colors.surfaceContainerLowest)
          : colors.surfaceContainerLowest,
      foregroundColor: enabled
          ? (style?.foreground ?? colors.onSurfaceVariant)
          : colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha),
      side: !enabled
          ? BorderSide(color: colors.outline.withValues(alpha: 0.5))
          : style == null
          ? BorderSide(color: colors.outline)
          : BorderSide.none,
      // A tone on an *action* styles the action; it is not a state that has
      // already happened. Using StatusTone.announcedTone here spoke false
      // states ("Error: Delete…", "Success: Resume…", "Info: Details"). Only
      // the cautionary tones carry a meaning worth hearing before acting,
      // and they use the same "Warning" cue as ConfirmDialog (see helper).
      announcedTone: _actionToneCue(tone),
      disabledHint: disabledHint,
    );
  }
}

/// The spoken, non-colour cue for a toned *action* chip, or null to keep the
/// bare action name.
///
/// [StatusTone.announcedTone] describes a **state** ("Success"/"Error"/
/// "Info") for the status widgets that use it — `StatusChip`, `StatusBanner`
/// and `ResultDialog`, where the tone reports something that has already
/// happened. An [AppActionChip] is different: its [AppActionChip.tone] is only
/// a visual style for an action the user is *about* to take. Announcing the
/// state word there was factually wrong — the documented danger-toned
/// "Delete agent Aurora" chip read as "Error: Delete agent Aurora" (nothing
/// had errored), a success-toned action claimed "Success" before it ran, and
/// an info-toned one added a meaningless "Info:" prefix. Those words also
/// contradicted this design system's own destructive-action cue,
/// `ConfirmDialog`'s "Warning: …".
///
/// Only the two cautionary tones carry meaning the user should hear before
/// committing the action, and both use "Warning" (matching ConfirmDialog).
/// Decorative tones prefix nothing: the action's own name (e.g. "Delete
/// agent Aurora", "Resume Agent") already says what it does, so no meaning is
/// lost by dropping the false state word and nothing is conveyed by colour
/// alone.
String? _actionToneCue(StatusTone? tone) => switch (tone) {
      StatusTone.danger || StatusTone.warning => tr('Warning'),
      _ => null,
    };

/// A themed, accessible filter/selection chip (the "toggle-like" chip).
///
/// Screens repeatedly hand-roll `FilterChip`s with the same defects — the
/// horizontal period selector in `stats_screen` is the canonical example:
///
///  * the label uses a raw `fontSize: 13` instead of a `textTheme` token
///    (pass-3 #74);
///  * the Material 3 default chip height is ~32dp, below the 48dp minimum
///    touch target (pass-22 #304);
///  * the selected period is conveyed by colour alone and never announced to
///    assistive technology (pass-1 #79);
///  * the fixed-width row of chips overflows at large OS text-scaling.
///
/// [AppFilterChip] fixes these in one place: a >= 48dp target, `labelLarge`
/// typography, theme-derived selected/unselected colours, and a single labelled
/// semantics node so the selected state is spoken. At least one of
/// [label]/[semanticLabel] must be non-empty, and a present-but-empty override
/// is ignored, so the chip can never render as an unnamed button (WCAG 4.1.2).
/// That node emits `selected`
/// on native and `checked` on web (mirroring Material's own chip): on a button
/// node the web engine maps `selected` to `aria-current`, which assistive tech
/// does not announce as a selection, so `checked` (aria-checked) is required
/// there for the state to be conveyed on every platform. The chip fills only as
/// much horizontal space as its label needs, so a row of them can live inside a
/// horizontally scrolling `SingleChildScrollView`.
///
/// Pass a null [onSelected] for a disabled chip. Per-screen adoption remains
/// with each owning dept.
class AppFilterChip extends StatelessWidget {
  const AppFilterChip({
    super.key,
    required this.label,
    required this.selected,
    this.onSelected,
    this.semanticLabel,
    this.disabledHint,
  }) : assert(
          label != '' || (semanticLabel != null && semanticLabel != ''),
          'Provide a non-empty label or semanticLabel so the chip has an '
          'accessible name',
        );

  /// The visible text, e.g. '24H' or '7D'.
  final String label;

  /// Whether this chip is currently selected; announced to assistive tech.
  final bool selected;

  /// Called with the *new* selected value when the chip is tapped. Pass null to
  /// render a disabled chip. Mirrors `FilterChip.onSelected`.
  final ValueChanged<bool>? onSelected;

  /// Overrides the default announcement ([semanticLabel] ?? [label]), e.g.
  /// 'Period: last 24 hours'.
  final String? semanticLabel;

  /// Optional hint exposed when the chip is disabled (null [onSelected]), so a
  /// dead affordance explains itself to assistive technology.
  final String? disabledHint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onSelected != null;

    // Prefer the first non-empty name source (see AppActionChip.build): a
    // present-but-empty override can never turn this into an unnamed button,
    // including in release builds where asserts are stripped.
    final String name =
        (semanticLabel?.isNotEmpty ?? false) ? semanticLabel! : label;

    return _ThemedChip(
      label: label,
      semanticLabel: name,
      onTap: enabled ? () => onSelected!(!selected) : null,
      // Disabled chips are muted rather than retaining the selected tint, so
      // they no longer look tappable; the selected state is still announced.
      backgroundColor: !enabled
          ? colors.surfaceContainerLowest
          : selected
          ? colors.primaryContainer
          : colors.surfaceContainerLowest,
      foregroundColor: !enabled
          ? colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha)
          : selected
          ? colors.onPrimaryContainer
          : colors.onSurfaceVariant,
      side: !enabled
          ? BorderSide(color: colors.outline.withValues(alpha: 0.5))
          : selected
          ? BorderSide.none
          : BorderSide(color: colors.outline),
      selected: selected,
      showCheckmark: selected,
      disabledHint: disabledHint,
    );
  }
}

/// Shared visual/semantic surface for [AppActionChip] and [AppFilterChip].
///
/// Mirrors the `InlineActionButton` pattern: one labelled [Semantics] node owns
/// the chip's name/selection/tap, and the entire visual subtree (including the
/// [InkWell] that handles physical taps) is hidden from the semantics tree so
/// assistive technology hears the chip exactly once. The outer [Semantics.onTap]
/// keeps assistive-tech activation flowing to the inner [InkWell].
class _ThemedChip extends StatelessWidget {
  const _ThemedChip({
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.side,
    this.icon,
    this.selected,
    this.showCheckmark = false,
    this.announcedTone,
    this.disabledHint,
  }) : assert(
          semanticLabel != '',
          'semanticLabel must not be empty; the chip needs an accessible name',
        );

  final String label;
  final String semanticLabel;
  final VoidCallback? onTap;
  final Color backgroundColor;
  final Color foregroundColor;
  final BorderSide side;
  final IconData? icon;
  final bool? selected;
  final bool showCheckmark;
  final String? announcedTone;
  final String? disabledHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onTap != null;
    // Prefixing the tone keeps a destructive/status chip's meaning available
    // without relying on its colour (e.g. "Error: Delete agent Aurora").
    final announcement = announcedTone == null
        ? semanticLabel
        : '$announcedTone: $semanticLabel';

    // Selection state must be exposed to assistive tech on every platform, but
    // the flag that does it differs by target. On native, `selected` on the
    // button node is announced as a selection state. On web, the engine maps
    // `selected` on a button-role node to `aria-current` (aria-selected is only
    // valid for gridcell/option/row/tab), which screen readers do NOT announce
    // as a selection — so a filter chip's on/off state would be invisible to a
    // screen-reader user in a web build. Flutter's own Material chip works
    // around exactly this by emitting `checked` (aria-checked) on web and
    // `selected` on native; mirror that here so this shared primitive keeps the
    // selection state announced in both. For a plain action chip `selected` is
    // null on both branches, so nothing changes for it.
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      selected: kIsWeb ? null : selected,
      checked: kIsWeb ? selected : null,
      label: announcement,
      hint: enabled ? null : disabledHint,
      onTap: onTap,
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AppSpacing.tapTarget,
            minHeight: AppSpacing.tapTarget,
          ),
          child: Material(
            color: backgroundColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.sm),
              side: side,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showCheckmark) ...[
                      Icon(Icons.check, size: 16, color: foregroundColor),
                      const SizedBox(width: AppSpacing.xxs),
                    ] else if (icon != null) ...[
                      Icon(icon, size: 16, color: foregroundColor),
                      const SizedBox(width: AppSpacing.xxs),
                    ],
                    // Keep a long label inside a width-constrained slot at
                    // large OS text-scaling instead of overflowing the chip's
                    // Row (Flutter's own Chip fades a single line for the same
                    // reason). The full label remains this chip's accessible
                    // name above; only the visual copy is ellipsised.
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: foregroundColor,
                          fontWeight: selected == true ? FontWeight.w600 : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
