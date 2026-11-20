import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'status_indicator.dart';

/// A themed, accessible inline action button (an icon with an optional label).
///
/// Screens repeatedly hand-roll small action buttons — the "Copy" / "Copy
/// Passkey" buttons in `connection_tab`, "Details" in `apps_tab`, "Configure"
/// and "Test model" icon buttons, the pause/resume icon on a dashboard agent
/// card — and across the audit that pattern has recurred with the same defects:
///
///  * the hit target is shrunk below 48dp with `minimumSize: Size.zero`,
///    `tapTargetSize: shrinkWrap` or `visualDensity: compact` (pass-22
///    `connection_tab` "Copy Passkey", pass-23 password "Copy", `apps_tab`
///    "Details"/"Configure"), failing Material 3 / WCAG 2.5.8;
///  * idle/toggled state is tinted with hardcoded `Colors.green/red/grey`
///    (`agent_card` pause/resume, `model_management` active-state icon),
///    ignoring dark mode and contrast;
///  * the label uses a raw `fontSize: 12/13` instead of a `textTheme` token, so
///    it ignores the theme and the OS text-scaling setting;
///  * a decorative `Icon` with no semantic label is left in the tree, and an
///    icon-only action has no accessible name at all;
///  * a dead affordance (e.g. "Configure" on an app with no schema, "Test" on a
///    blank model) is offered with no explanation of why it cannot be used.
///
/// [InlineActionButton] fixes all of these in one place:
///
///  * a [ConstrainedBox] guarantees a >= 48dp target in both dimensions and the
///    `ExcludeSemantics` visuals never shrink it;
///  * colours come from the ambient [ColorScheme], either the scheme's `primary`
///    or a theme-derived semantic [tone], so they read correctly in light and
///    dark schemes;
///  * typography is a `textTheme` token and spacing uses [AppSpacing];
///  * one labelled `Semantics(button: true)` node is the action's accessible
///    name ([semanticLabel], defaulting to the visible [label]), the decorative
///    icon and text are excluded so nothing is announced twice, and a null
///    [onPressed] yields a disabled button with an optional [disabledHint];
///  * the ink splash is clipped to a themed rounded rectangle.
///
/// Pass a null [onPressed] for a disabled action; supply [disabledHint] to say
/// why it is unavailable. For icon-only actions, [semanticLabel] is required
/// because there is no visible text to name the control. This is a compact
/// inline action, not a primary call-to-action — use `LoadingButton` for busy
/// Save/Add style buttons. Per-screen adoption remains with each owning dept.
class InlineActionButton extends StatelessWidget {
  const InlineActionButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.label,
    this.semanticLabel,
    this.tone,
    this.disabledHint,
    this.iconSize = 18,
  }) : assert(
          (semanticLabel != null && semanticLabel != '') ||
              (label != null && label != ''),
          'Provide a non-empty visible label or a non-empty semanticLabel so '
          'the action always has an accessible name',
        );

  /// The decorative glyph for the action, e.g. `Icons.copy` or
  /// `Icons.settings`. It is excluded from the semantics tree because the
  /// action's name comes from [semanticLabel] / [label].
  final IconData icon;

  /// Called when the action is tapped. Pass null to render a disabled button.
  final VoidCallback? onPressed;

  /// Optional visible label, e.g. 'Copy' or 'Details'. When omitted the button
  /// is icon-only and [semanticLabel] must be supplied.
  final String? label;

  /// The single phrase announced by assistive technology, e.g. 'Copy password'
  /// or 'Configure app'. Defaults to the visible [label]. Required for
  /// icon-only actions.
  final String? semanticLabel;

  /// Optional semantic role used to tint the icon and label with a
  /// theme-derived colour (e.g. `success` for a running agent, `danger` for a
  /// destructive action). Falls back to the scheme's `primary` when omitted.
  final StatusTone? tone;

  /// Optional hint exposed when the button is disabled, e.g. 'Name required',
  /// so a dead affordance explains itself to assistive technology.
  final String? disabledHint;

  /// Diameter of the leading icon in logical pixels. Defaults to 18.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = onPressed != null;

    // `dot` is the mid-tone semantic role for a mark drawn directly on a
    // surface; it derives from the ambient ColorScheme so the action adapts to
    // the active theme. Disabled actions use a low-emphasis, still-visible
    // foreground rather than a hardcoded grey.
    final Color foreground = enabled
        ? (tone?.style(colors).dot ?? colors.primary)
        : colors.onSurface.withValues(alpha: AppTheme.disabledContentAlpha);

    // The constructor assert guarantees at least one name source is non-empty,
    // but either source may be present-and-empty while the other is valid. Pick
    // the first non-empty one so the button can never be announced as an
    // unnamed control (the exact defect this primitive exists to prevent).
    final String name =
        (semanticLabel?.isNotEmpty ?? false) ? semanticLabel! : label!;

    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: name,
      hint: enabled ? null : disabledHint,
      onTap: enabled ? onPressed : null,
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: AppSpacing.tapTarget,
            minHeight: AppSpacing.tapTarget,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxs,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: iconSize, color: foreground),
                    if (label != null) ...[
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        label!,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: foreground,
                        ),
                      ),
                    ],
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
