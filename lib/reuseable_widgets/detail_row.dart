import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// A themed, overflow-safe "label — value" row.
///
/// Detail cards and status lists repeatedly hand-roll this as a `Row` of two
/// raw `TextStyle(fontSize: 13)` texts. That pattern has three problems:
///
///  * a long value (a model reference, a keyring/service name, a timestamp)
///    has no `Flexible`/`Expanded`, so it clips or throws a render-overflow
///    error on narrow phones and at large OS text-scaling;
///  * the pinned 13px size ignores the theme's text theme and the OS text
///    scaling setting;
///  * the two sibling `Text`s are announced as disconnected nodes, so screen
///    readers never hear a coherent "label: value" phrase.
///
/// [DetailRow] fixes all three in one place: the value is right-aligned inside
/// a [Flexible] (it wraps, and only ellipsises a single unbreakable token),
/// both texts use `textTheme` tokens, and one labelled [Semantics] node speaks
/// the pair as a single announcement.
///
/// When [valueColor] is used to convey a status, pass a [semanticLabel] that
/// speaks the meaning too (e.g. `'Status: Connected'`) so colour is never the
/// only cue.
class DetailRow extends StatelessWidget {
  const DetailRow({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.semanticLabel,
    this.verticalPadding = AppSpacing.xxs,
  });

  /// A row whose value is a backend ISO-8601 [timestamp], formatted through the
  /// shared [AppTimeFormat] so server time reads identically on every surface
  /// (the dashboard, onboarding and the Settings connection tab each otherwise
  /// worded it differently — findings #487/#495).
  ///
  /// Pass the raw `BackendInfo.timestamp` (or the dashboard's `lastUpdated`)
  /// straight in; an empty/malformed value becomes [AppTimeFormat.fallback]
  /// rather than leaking a technical string. No [semanticLabel] override is
  /// needed: the default `'$label: $value'` already names the formatted time.
  DetailRow.serverTime(
    String label,
    String? timestamp, {
    Key? key,
    String fallback = AppTimeFormat.fallback,
    double verticalPadding = AppSpacing.xxs,
  }) : this(
          key: key,
          label: label,
          value: AppTimeFormat.serverTime(timestamp, fallback: fallback),
          verticalPadding: verticalPadding,
        );

  /// The field name shown on the left, e.g. 'Version' or 'Status'.
  final String label;

  /// The value shown on the right, e.g. a version string or model reference.
  final String value;

  /// Optional foreground for the value (e.g. a themed status colour).
  ///
  /// If this carries meaning, also supply [semanticLabel].
  final Color? valueColor;

  /// Overrides the default `'$label: $value'` announcement. Use this when the
  /// value's colour or wording needs a more precise spoken form.
  final String? semanticLabel;

  /// Vertical padding around the row. Defaults to the 4dp grid unit so rows
  /// keep a compact rhythm without hardcoding `EdgeInsets` per screen.
  final double verticalPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
      color: colors.onSurfaceVariant,
    );
    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      color: valueColor,
    );

    // One coherent announcement ("Version: 1.2.3") instead of two disconnected
    // text nodes. The visuals are excluded so the phrase is not spoken twice.
    return Semantics(
      container: true,
      label: semanticLabel ?? '$label: $value',
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: verticalPadding),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                flex: 1,
                child: Text(label, style: labelStyle),
              ),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                flex: 2,
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  // Soft-wrap long values onto another line; ellipsis only
                  // kicks in for a single token too wide to fit at all, so a
                  // render-overflow error can never be thrown.
                  overflow: TextOverflow.ellipsis,
                  style: valueStyle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
