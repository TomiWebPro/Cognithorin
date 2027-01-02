import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../orbit/orbit_choices.dart';
import '../orbit/orbit_options.dart';
import '../reuseable_widgets/settings_switch.dart';
import '../services/api_service/api_client.dart';
import '../theme/experimental_mode.dart';
import '../theme/theme.dart';

/// The settings card that turns [ExperimentalMode] on and off and chooses what
/// it shows: the 1999 look or the Cogito view.
class ExperimentalModeCard extends StatelessWidget {
  const ExperimentalModeCard({super.key, required this.apiClient});

  final ApiClient apiClient;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = OrbitChoices.instance;
    return Card(
      child: ListenableBuilder(
        listenable: Listenable.merge([ExperimentalMode.instance, choices]),
        builder: (context, _) {
          final enabled = ExperimentalMode.instance.value;
          final orbit = choices.view == ExperimentalView.orbit;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsSwitch(
                label: tr('Experimental mode'),
                helperText: tr(
                  'Shows the 1999 look or the Cogito view. Saved on this device only.',
                ),
                icon: Icons.science_outlined,
                padding: AppSpacing.padding,
                value: enabled,
                onChanged: ExperimentalMode.instance.setEnabled,
              ),
              if (enabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    0,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      OrbitChoice<ExperimentalView>(
                        label: tr('What it shows'),
                        value: choices.view,
                        options: {
                          ExperimentalView.look1999: tr('1999 look'),
                          ExperimentalView.orbit: tr('Cogito'),
                        },
                        onChanged: choices.setView,
                      ),
                      if (orbit) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          tr(
                            'Cogito shows all agents at work on one full screen. Open it with the round button at the top of the agent list.',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        OrbitOptions(apiClient: apiClient),
                      ],
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
