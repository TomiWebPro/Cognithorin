import 'package:flutter/material.dart';

/// Honest, read-only explanation for an installation whose manifest declares
/// no configurable fields.
///
/// The capability lifecycle browser offers Configure on every installed app so
/// settings stay accessible in every state. When a manifest genuinely has no
/// schema there is no form to render — showing an error snackbar left a dead
/// action. This view keeps the action real by explaining why nothing can be
/// edited and whether a stored configuration exists. Stored values are never
/// echoed: secrets must never cross into a readable surface, and the backend
/// exposes no field-by-field view of an undeclared config either.
class NoSettingsDialog extends StatelessWidget {
  const NoSettingsDialog({
    super.key,
    required this.appName,
    required this.agentName,
    required this.hasStoredConfig,
  });

  final String appName;
  final String agentName;
  final bool hasStoredConfig;

  static const String noFieldsNotice =
      'This app declares no configurable fields, so there is no form to edit.';
  static const String storedConfigNotice =
      'A configuration is stored for this installation, but the backend '
      'exposes no fields to inspect or edit here. Stored values are never '
      'shown.';
  static const String emptyConfigNotice =
      'No configuration is stored for this installation.';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Settings for $appName'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$agentName: $noFieldsNotice',
              style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          Text(
            hasStoredConfig ? storedConfigNotice : emptyConfigNotice,
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
