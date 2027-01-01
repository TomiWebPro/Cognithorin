import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// The settings card that chooses the app's language.
class AppLanguageCard extends StatelessWidget {
  const AppLanguageCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choice = AppLanguageChoice.instance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: ListenableBuilder(
          listenable: choice,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(tr('Language'), style: theme.textTheme.titleMedium),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                tr(
                  'Saved on this device only. Text that comes from the backend '
                  'stays as the backend sends it.',
                ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final language in [null, ...AppLanguage.values])
                    ChoiceChip(
                      label: Text(
                        language?.nativeName ?? tr('Follow the system'),
                        // Picks the right glyphs for each language's own name.
                        locale: language?.locale,
                      ),
                      selected: language == choice.chosen,
                      onSelected: (_) => choice.choose(language),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
