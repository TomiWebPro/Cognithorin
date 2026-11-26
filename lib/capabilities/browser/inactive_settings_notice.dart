import 'package:flutter/material.dart';

import 'settings_apply_state.dart';

/// Makes an inactive setting honest inside the Configure dialog.
///
/// The lifecycle browser already labels a disabled capability, but the settings
/// form used to open on "Configure Weather for Alpha" with editable fields and
/// a Save button and give no hint that nothing there applies yet. The vision
/// requires a saved-but-inactive setting to say so, and requires settings to
/// stay inspectable and editable while clearly marked inactive. This notice
/// does exactly that without disabling the form or inventing an apply verdict
/// the backend cannot report.
class InactiveSettingsNotice extends StatelessWidget {
  const InactiveSettingsNotice({super.key, required this.state});

  final SettingsApplyState state;

  /// Full explanation, including the per-field apply-timing gap, one tooltip
  /// away from the short label.
  String get explanation =>
      '${state.reason} ${SettingsApplyState.applyTimingGap}';

  @override
  Widget build(BuildContext context) {
    if (!state.inactive) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Tooltip(
        message: explanation,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.orange.shade50,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.orange.shade200),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: Colors.orange.shade800),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.notice,
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      SettingsApplyState.applyTimingGap,
                      style: const TextStyle(
                          fontSize: 10, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
