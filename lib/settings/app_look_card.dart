import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../orbit/orbit_choices.dart';
import '../theme/app_look.dart';
import '../theme/app_look_style.dart';
import '../theme/experimental_mode.dart';
import '../theme/theme.dart';

/// The settings card that chooses the app's look.
class AppLookCard extends StatelessWidget {
  const AppLookCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choice = AppLookChoice.instance;
    return Card(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          choice,
          ExperimentalMode.instance,
          OrbitChoices.instance,
        ]),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.xs,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      tr('Appearance'),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    ExperimentalMode.instance.value &&
                            OrbitChoices.instance.view ==
                                ExperimentalView.look1999
                        ? tr(
                            'Experimental mode is on and shows the 1999 look. Your choice here returns when you turn it off.',
                          )
                        : tr(
                            'Follows the light or dark mode of this device. Saved on this device only.',
                          ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            for (final look in AppLook.values)
              _LookOption(
                look: look,
                selected: look == choice.value,
                onTap: () => choice.choose(look),
              ),
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      ),
    );
  }
}

class _LookOption extends StatelessWidget {
  const _LookOption({
    required this.look,
    required this.selected,
    required this.onTap,
  });

  final AppLook look;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                _LookPreview(look: look, selected: selected),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(look.label, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        look.description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                ExcludeSemantics(
                  child: Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 22,
                    color: selected ? colors.primary : colors.outline,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A thumbnail of the app made from the look's real card and button themes.
class _LookPreview extends StatelessWidget {
  const _LookPreview({required this.look, required this.selected});

  final AppLook look;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final ambient = Theme.of(context).colorScheme;
    // The system's mode, not the ambient theme's: the 1999 look is always dark.
    final theme = MediaQuery.platformBrightnessOf(context) == Brightness.dark
        ? look.dark
        : look.light;
    final colors = theme.colorScheme;
    Widget bar(double width, Color color, {double height = 3}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
    return Container(
      width: 88,
      height: 60,
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(
          color: selected ? ambient.primary : ambient.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(26, colors.onSurface, height: 4),
          const SizedBox(height: 5),
          Expanded(
            child: Material(
              color: theme.cardTheme.color,
              elevation: theme.cardTheme.elevation ?? 0,
              shadowColor: theme.cardTheme.shadowColor,
              // A third of the real corner, to match the thumbnail's size.
              shape: theme.cardTheme.shape?.scale(0.34),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          bar(24, colors.onSurface),
                          const SizedBox(height: 4),
                          bar(16, colors.onSurfaceVariant),
                        ],
                      ),
                    ),
                    Container(
                      width: 20,
                      height: 10,
                      decoration: ShapeDecoration(
                        color:
                            theme.filledButtonTheme.style?.backgroundColor
                                ?.resolve(const {}) ??
                            colors.primary,
                        shape:
                            theme.filledButtonTheme.style?.shape
                                ?.resolve(const {})
                                ?.scale(0.25) ??
                            const StadiumBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
