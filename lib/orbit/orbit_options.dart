import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/settings_switch.dart';
import '../services/api_service/api_client.dart';
import '../theme/theme.dart';
import 'orbit_choices.dart';
import 'orbit_model_choice.dart';
import 'orbit_self.dart';

/// The choices of the Orbit view, used in Settings and inside the view.
class OrbitOptions extends StatelessWidget {
  const OrbitOptions({super.key, required this.apiClient});

  final ApiClient apiClient;

  @override
  Widget build(BuildContext context) {
    final choices = OrbitChoices.instance;
    return ListenableBuilder(
      listenable: choices,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          OrbitChoice<OrbitStyle>(
            label: tr('Strands made of'),
            value: choices.style,
            options: {
              OrbitStyle.particles: tr('Particles'),
              OrbitStyle.lines: tr('Lines'),
            },
            onChanged: choices.setStyle,
          ),
          const SizedBox(height: AppSpacing.md),
          OrbitChoice<int>(
            label: tr('Agents twisting together'),
            help: tr(
              'Up to two more fly beside them as comets, the lightest models first.',
            ),
            value: choices.maxStrands,
            options: {3: tr('Up to 3'), 4: tr('Up to 4')},
            onChanged: choices.setMaxStrands,
          ),
          const SizedBox(height: AppSpacing.xs),
          SettingsSwitch(
            label: tr('Join the strands'),
            helperText: tr(
              'You become one more strand, in the middle and never a comet. What you say to an agent goes from yours to its own.',
            ),
            value: choices.joined,
            onChanged: choices.setJoined,
          ),
          if (choices.joined) ...[
            const SizedBox(height: AppSpacing.sm),
            const OrbitSelf(),
          ],
          SettingsSwitch(
            label: tr('Plain words by a light model'),
            helperText: tr(
              'A light model from each agent\'s own provider puts its thinking into plain sentences and small diagrams. This uses your account there. When off, fixed rules do it for free.',
            ),
            value: choices.plainWords,
            onChanged: choices.setPlainWords,
          ),
          if (choices.plainWords) OrbitModelChoice(apiClient: apiClient),
        ],
      ),
    );
  }
}

/// A named choice between a few short options.
class OrbitChoice<T> extends StatelessWidget {
  const OrbitChoice({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.help,
  });

  final String label;
  final String? help;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: label,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Text(label, style: theme.textTheme.bodyLarge),
          ),
          if (help != null) ...[
            const SizedBox(height: 2),
            Text(
              help!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
          SegmentedButton<T>(
            showSelectedIcon: false,
            segments: [
              for (final MapEntry(:key, value: name) in options.entries)
                ButtonSegment(value: key, label: Text(name)),
            ],
            selected: {value},
            onSelectionChanged: (chosen) => onChanged(chosen.first),
          ),
        ],
      ),
    );
  }
}
