import 'package:flutter/material.dart';

import 'config_readiness.dart';

/// Compact, truthful note for an installation whose manifest declares required
/// fields with no stored value or declared default.
///
/// The same condition is rendered in the catalog row and in the Enabled Apps
/// card. The latter matters: this backend auto-enables on install and never
/// validates settings, so an enabled installation can be missing required
/// configuration. Without this note the live-world card let it masquerade as a
/// healthy app — hiding the needs-configuration condition from the very view
/// that is supposed to show the agent's world honestly.
///
/// Only declared field keys are shown. Stored values (including secrets) are
/// never echoed. The tooltip carries the full explanation, including the honest
/// caveat that this backend does not validate or block enablement, so the note
/// never implies a validated state the backend does not have.
class ConfigReadinessNotice extends StatelessWidget {
  const ConfigReadinessNotice({super.key, required this.readiness});

  final ConfigReadiness readiness;

  @override
  Widget build(BuildContext context) {
    if (!readiness.needsAttention) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Tooltip(
        message: readiness.explanation,
        child: Text(
          readiness.label,
          style: TextStyle(fontSize: 10, color: Colors.orange.shade800),
        ),
      ),
    );
  }
}
