import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'status_indicator.dart';

/// A themed, accessible "icon + count" statistic chip.
///
/// Dashboard cards and summary rows repeatedly hand-roll this as a `Row` of a
/// decorative [Icon] and a bare count `Text` (see the pass-12
/// `agent_card._miniChip` finding). That pattern has three problems:
///
///  * the icon and number are announced as disconnected, context-free nodes —
///    assistive technology says "3", "5", "1/4" without ever saying *what* they
///    count, and the icon's meaning is never spoken;
///  * the pair is often recoloured with a hardcoded status `Color`, ignoring
///    dark mode and contrast;
///  * the pinned `fontSize` and inline paddings ignore the text theme and the
///    OS text-scaling setting.
///
/// [MetricChip] fixes all three in one place:
///
///  * the required [semanticLabel] is the chip's single spoken phrase (e.g.
///    `'Notes: 3'`), and the visual icon/number are excluded from the semantics
///    tree so the phrase is announced exactly once — the same labelled-node
///    pattern used by [StatusChip], [DetailRow] and [EmptyState];
///  * colours come from the ambient [ColorScheme] — muted metadata by default,
///    or a theme-derived semantic colour when [tone] is supplied — so the chip
///    reads correctly in both light and dark schemes;
///  * typography uses a `textTheme` token and spacing uses [AppSpacing].
///
/// This is a non-interactive display chip, so it carries no tap target.
class MetricChip extends StatelessWidget {
  const MetricChip({
    super.key,
    required this.icon,
    required this.value,
    required this.semanticLabel,
    this.tone,
    this.iconSize = 14,
  }) : assert(semanticLabel != '', 'semanticLabel must not be empty');

  /// The decorative glyph that hints at what is being counted, e.g.
  /// `Icons.note` or `Icons.alarms`.
  final IconData icon;

  /// The visible count or value, e.g. `'3'` or `'1/4'`.
  final String value;

  /// The single phrase announced by assistive technology, e.g. `'Notes: 3'`
  /// or `'Apps enabled: 1 of 4'`. Required because the icon alone is decorative
  /// and gives screen readers no context for [value].
  final String semanticLabel;

  /// Optional semantic role. When supplied, the icon and number are tinted
  /// with the tone's theme-derived colour (e.g. a warning when an app count is
  /// zero) instead of the default muted metadata colour.
  final StatusTone? tone;

  /// Diameter of the leading icon in logical pixels. Defaults to 14 so it sits
  /// alongside `bodySmall` text in a compact stat row.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    // `dot` is the mid-tone semantic role intended for a mark drawn directly
    // on a surface, and it is derived from the ambient ColorScheme so it
    // adapts to the active theme. Without a tone, use low-emphasis metadata.
    final Color color = tone == null
        ? colors.onSurfaceVariant
        : tone!.style(colors).dot;

    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: iconSize, color: color),
            const SizedBox(width: AppSpacing.xxs),
            // A long value (e.g. a count like "1,234 of 10,000") must not
            // overflow the chip at large OS text-scaling / narrow widths.
            // Ellipsise the visual copy; the full value stays this chip's
            // labelled Semantics node above.
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
