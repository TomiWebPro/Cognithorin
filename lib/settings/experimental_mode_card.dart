import 'package:flutter/material.dart';

import '../reuseable_widgets/settings_switch.dart';
import '../theme/experimental_mode.dart';
import '../theme/theme.dart';

/// The settings card that turns [ExperimentalMode] on and off.
class ExperimentalModeCard extends StatelessWidget {
  const ExperimentalModeCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ValueListenableBuilder<bool>(
        valueListenable: ExperimentalMode.instance,
        builder: (context, enabled, _) => SettingsSwitch(
          label: 'Experimental mode',
          helperText:
              'Shows the app in the 1999 look. '
              'Saved on this device only.',
          icon: Icons.science_outlined,
          padding: AppSpacing.padding,
          value: enabled,
          onChanged: ExperimentalMode.instance.setEnabled,
        ),
      ),
    );
  }
}
