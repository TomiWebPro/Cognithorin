import 'package:flutter/material.dart';

import 'capability_lifecycle.dart';

/// Compact lifecycle state for a collapsed capability row.
///
/// The full [CapabilityStateBadge] explains a state inside an expanded card,
/// which means a catalog of many capabilities had to be opened one by one just
/// to learn whether each one was available, disabled, enabled or unavailable.
/// This chip makes the one truthful state for the selected agent readable at a
/// glance while keeping its full explanation one long-press/hover away.
///
/// It renders only what [resolveCapabilityLifecycle] already derives — no app
/// identifiers or per-app rules are involved.
class CapabilityStateChip extends StatelessWidget {
  const CapabilityStateChip({super.key, required this.lifecycle});

  final CapabilityLifecycle lifecycle;

  /// Shares the badge's colour mapping so a state never means one thing in the
  /// collapsed row and another in the expanded card.
  static Color stateColor(BuildContext context, CapabilityLifecycle lifecycle) {
    if (lifecycle.state == CapabilityLifecycleState.unavailable) {
      return Theme.of(context).colorScheme.error;
    }
    if (lifecycle.state == CapabilityLifecycleState.enabled) {
      return Colors.green.shade700;
    }
    return Colors.grey.shade700;
  }

  @override
  Widget build(BuildContext context) {
    final color = stateColor(context, lifecycle);
    return Tooltip(
      message: lifecycle.reason,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          lifecycle.label,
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
