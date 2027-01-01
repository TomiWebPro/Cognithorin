import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';
import 'status_indicator.dart';

/// A themed, accessible drop-in for icon-only [IconButton] actions.
///
/// Screens use bare `IconButton`s for app-bar actions, list-tile trailing
/// actions and card-corner controls, and across the audit that pattern has
/// recurred with the same defects:
///
///  * an icon-only action has **no accessible name** — no `tooltip`, no
///    `Semantics` label — so assistive technology announces a context-free
///    "button" (close #62, #65, #83, #84, and the "add tooltips to all icon-only
///    actions" findings);
///  * the idle/destructive state is tinted with hardcoded
///    `Colors.red`/`Colors.green`/`Colors.orange` (delete/cancel, pause/resume,
///    status toggles), ignoring dark mode and contrast (#212, #65, #83);
///  * an in-flight action stays enabled and offers no busy feedback, so a fast
///    double tap issues two conflicting writes (#397 install, #417 pause/resume,
///    #434 switches) or the icon swaps to a bare, themed-by-default spinner
///    that is invisible on a tinted button (#421);
///  * a dead affordance (e.g. "Test model" on a blank row, "Configure" on an
///    app with no schema) stays tappable but silently no-ops, with no disabled
///    hint (#247, #264);
///  * the target is shrunk below 48dp with `visualDensity: compact` / a custom
///    `minimumSize` (#64).
///
/// [AppIconButton] fixes all of these in one place while remaining a *real*
/// Material [IconButton], so it drops straight into the same slots:
///
///  * [label] is **required** and drives both the tooltip (for sighted users)
///    and one labelled `Semantics(button: true)` node (for assistive tech), with
///    an optional [semanticLabel]/[tooltip] override when the spoken and visual
///    wording should differ;
///  * [tone] tints the icon with a guaranteed-contrast, theme-derived role —
///    e.g. [StatusTone.danger] for a destructive delete, instead of raw red —
///    and the decorative glyph is excluded from semantics so nothing is spoken
///    twice;
///  * [busy] disables the button and replaces the glyph with a themed
///    `CircularProgressIndicator` that honours the shared [AppMotion]
///    reduce-motion policy, excluded from semantics, so the action cannot be
///    double-submitted and its name stays stable;
///  * a null [onPressed] renders a disabled button whose [disabledHint] is
///    spoken, so a dead affordance explains itself;
///  * a 48dp minimum target is set explicitly, independent of theme wiring.
///
/// Use this for a single, icon-only action in an app bar, list tile or card
/// corner. Use `LoadingButton` for a busy labelled call-to-action and
/// `InlineActionButton` for a compact inline icon-with-optional-label action.
/// Per-screen adoption remains with each owning dept.
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tone,
    this.busy = false,
    this.disabledHint,
    this.semanticLabel,
    this.tooltip,
    this.iconSize = 24,
  }) : assert(label != '', 'label must not be empty'),
       assert(
         semanticLabel == null || semanticLabel != '',
         'semanticLabel must not be empty; omit it to fall back to label',
       );

  /// The decorative glyph, e.g. `Icons.close` or `Icons.delete_outline`. It is
  /// excluded from the semantics tree because [label] names the action.
  final IconData icon;

  /// The **required** accessible name, e.g. 'Close' or 'Delete note'. Drives
  /// both the tooltip and (via [semanticLabel] when set) the spoken label, so
  /// an icon-only action is never an unnamed button.
  final String label;

  /// Called when the action is tapped. Pass null for a disabled button; use
  /// [disabledHint] to say why. Ignored while [busy].
  final VoidCallback? onPressed;

  /// Optional semantic role used to tint the icon with a theme-derived colour
  /// (e.g. [StatusTone.danger] for a destructive action) instead of the
  /// default, high-emphasis `onSurfaceVariant`. Adapts to light/dark schemes.
  final StatusTone? tone;

  /// Whether the action is in flight. The button is disabled, repeat taps are
  /// ignored and the glyph is replaced by a themed, reduce-motion-aware busy
  /// spinner. [label] remains the button's accessible name throughout.
  final bool busy;

  /// Optional hint exposed when the button is disabled (null [onPressed] or
  /// [busy]), e.g. 'Name required', so a dead affordance explains itself to
  /// assistive technology.
  final String? disabledHint;

  /// Overrides the spoken label, e.g. 'Delete agent Aurora' for a screen with
  /// several agents. Defaults to [label].
  final String? semanticLabel;

  /// Overrides the visual tooltip text. Defaults to [label] when omitted or
  /// empty — a present-but-empty override must not strip the hover/long-press
  /// hint from an icon-only action. The tooltip is visual-only here — the
  /// accessible name comes from the [Semantics] node.
  final String? tooltip;

  /// Diameter of the glyph/busy spinner in logical pixels. Defaults to 24.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null && !busy;

    // A tone's `dot` is the mid-tone role intended for a mark drawn directly
    // on a surface, so it contrasts in both light and dark schemes. Without a
    // tone, use the high-emphasis surface text role that Material's enabled
    // IconButton uses. Disabled glyphs use a low-emphasis, still-visible role.
    final Color foreground = tone?.style(colors).dot ?? colors.onSurfaceVariant;

    final Widget visual = IconButton(
      // The tooltip is for sighted users (hover/long-press). It is wrapped in
      // ExcludeSemantics below, so the single outer node is the only thing
      // assistive technology announces — no duplicate "Close, button" read-out.
      // Resolve an empty tooltip override to [label], exactly as the spoken
      // name below falls back from an empty [semanticLabel] to [label] and as
      // the sibling InlineActionButton resolves its own tooltip. A present-
      // but-empty [tooltip] would otherwise leave an icon-only action with no
      // hover/long-press hint for sighted users — the very defect [label] and
      // the tooltip exist to prevent. [label] is asserted non-empty, so the
      // fallback can never yield an empty bubble.
      tooltip: (tooltip?.isNotEmpty ?? false) ? tooltip! : label,
      onPressed: enabled ? onPressed : null,
      style: IconButton.styleFrom(
        foregroundColor: foreground,
        disabledForegroundColor:
            colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha),
        iconSize: iconSize,
        // main.dart does not wire the app-wide iconButtonTheme, so guarantee
        // the target locally as well as documenting the intent.
        minimumSize: AppTheme.iconButtonMinimumSize,
      ),
      icon: busy
          ? ExcludeSemantics(
              child: SizedBox(
                width: iconSize,
                height: iconSize,
                child: CircularProgressIndicator(
                  // Apply the shared motion-accessibility policy: freeze the
                  // indeterminate busy spinner into a static mark under
                  // reduce-motion. The label/announcement never changes, so
                  // no false progress is implied.
                  value: AppMotion.resolvedProgress(context, null),
                  strokeWidth: 2,
                  color: foreground,
                ),
              ),
            )
          : Icon(icon),
    );

    // One labelled, activatable node owns the action's name and tap. The real
    // IconButton (including its tooltip) is excluded so the control is spoken
    // exactly once and its name never disappears while busy.
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      // Mirror the non-empty-name resolution so a present-but-empty override
      // can never turn this icon-only action into an unnamed button.
      label: (semanticLabel?.isNotEmpty ?? false) ? semanticLabel! : label,
      hint: busy ? tr('In progress') : (enabled ? null : disabledHint),
      onTap: enabled ? onPressed : null,
      child: ExcludeSemantics(child: visual),
    );
  }
}
