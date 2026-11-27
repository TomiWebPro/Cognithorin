import 'package:flutter/material.dart';

import 'config_readiness.dart';

/// Compact needs-configuration marker for a collapsed capability row.
///
/// Collapsed rows are the scannable lifecycle view of the catalog. They already
/// carry a [CapabilityStateChip], but that chip reports only the backend's
/// installed/enabled/available truth: because this backend auto-enables without
/// validating settings, a row could read "Enabled" in green while its manifest
/// declared a required field with no stored value. That hid the needs-
/// configuration condition until the row was expanded — the exact condition the
/// browser exists to make observable.
///
/// This chip reuses [ConfigReadiness] so it cannot disagree with the note in the
/// expanded row or the Enabled Apps card. It shows only a count; the field keys
/// and the honest backend-gap caveat live in the tooltip, matching the other
/// state chips. No action is disabled or added on this basis: this backend does
/// not validate or block enablement, so Configure and the switch stay real.
class ConfigReadinessChip extends StatelessWidget {
  const ConfigReadinessChip({super.key, required this.readiness});

  final ConfigReadiness readiness;

  /// Shares the compact note's colour so a state never means one thing in the
  /// collapsed row and another in the expanded card.
  static Color color(BuildContext context) => Colors.orange.shade800;

  @override
  Widget build(BuildContext context) {
    if (!readiness.needsAttention) return const SizedBox.shrink();
    final color = ConfigReadinessChip.color(context);
    return Tooltip(
      message: readiness.explanation,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          readiness.chipLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ),
    );
  }
}
