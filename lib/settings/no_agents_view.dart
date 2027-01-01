import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// Empty state for agent-scoped data tabs (Notes / Diary / Alarms).
///
/// These tabs used to show a bare "No agents available" with no way forward:
/// the only place an agent can be created is the Agents tab, which the user had
/// to find in the sidebar. That is a navigation dead-end — the same problem the
/// Models empty state solves by linking to Providers. Offer a direct action to
/// hop to the Agents tab so the empty state explains *and* resolves itself.
class NoAgentsView extends StatelessWidget {
  /// Jumps to the Agents tab (index 3 in SettingsScreen).
  final VoidCallback? onOpenAgents;
  final String message;

  const NoAgentsView({
    super.key,
    required this.onOpenAgents,
    this.message = 'No agents available',
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.person_off, size: 48, color: Colors.grey),
          const SizedBox(height: 12),
          Text(message, style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 4),
          Text(
            tr('Add an agent, then come back to see its data here.'),
            style: TextStyle(fontSize: 13, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
          if (onOpenAgents != null) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onOpenAgents,
              icon: const Icon(Icons.person_add, size: 18),
              label: Text(tr('Go to Agents')),
            ),
          ],
        ],
      ),
    );
  }
}
