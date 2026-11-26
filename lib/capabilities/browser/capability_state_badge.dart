import 'package:flutter/material.dart';

import 'capability_lifecycle.dart';

/// Compact, readable lifecycle state for one capability in the browser.
///
/// The reason line makes a disabled control explainable instead of leaving the
/// user guessing why an action is missing.
class CapabilityStateBadge extends StatelessWidget {
  const CapabilityStateBadge({super.key, required this.lifecycle});

  final CapabilityLifecycle lifecycle;

  @override
  Widget build(BuildContext context) {
    final unavailable = lifecycle.state == CapabilityLifecycleState.unavailable;
    final enabled = lifecycle.state == CapabilityLifecycleState.enabled;
    final color = unavailable
        ? Theme.of(context).colorScheme.error
        : enabled
        ? Colors.green.shade700
        : Colors.grey.shade700;

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Icon(Icons.circle, size: 7, color: color),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  lifecycle.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
                Text(
                  lifecycle.reason,
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
