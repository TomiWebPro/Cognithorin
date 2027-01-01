import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/models.dart';
import '../services/api_service/provider_service.dart';
import '../theme/theme.dart';
import 'orbit_choices.dart';

/// Shows which model puts the thinking into plain words, and lets the user
/// choose another from everything that is connected.
class OrbitModelChoice extends StatelessWidget {
  const OrbitModelChoice({super.key, required this.apiClient});

  final ApiClient apiClient;

  Future<void> _choose(BuildContext context) async {
    final chosen = await showDialog<(String?,)>(
      context: context,
      builder: (_) => _ModelDialog(apiClient: apiClient),
    );
    if (chosen != null) await OrbitChoices.instance.setPlainModel(chosen.$1);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = OrbitChoices.instance.plainModel;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                model == null
                    ? tr('Chosen automatically')
                    : model.split('::').last,
                style: theme.textTheme.bodyMedium,
              ),
              Text(
                model == null
                    ? tr(
                        'By names like Flash, Mini or Haiku first, then by price.',
                      )
                    : tr(
                        'Used for every agent. Their thinking is sent to {0}.',
                        [model.split('::').first],
                      ),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        TextButton(
          onPressed: () => _choose(context),
          child: Text(tr('Choose model')),
        ),
      ],
    );
  }
}

class _ModelDialog extends StatefulWidget {
  const _ModelDialog({required this.apiClient});

  final ApiClient apiClient;

  @override
  State<_ModelDialog> createState() => _ModelDialogState();
}

class _ModelDialogState extends State<_ModelDialog> {
  late final Future<List<ProviderRecord>> _providers = ProviderService(
    widget.apiClient,
  ).getProviders();
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr('Model for plain words')),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                labelText: tr('Search'),
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (text) =>
                  setState(() => _search = text.trim().toLowerCase()),
            ),
            const SizedBox(height: AppSpacing.xs),
            Expanded(
              child: FutureBuilder(
                future: _providers,
                builder: (context, found) {
                  if (found.hasError) {
                    return Center(
                      child: Text(tr('The list of models could not be read.')),
                    );
                  }
                  final providers = found.data;
                  if (providers == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final models = [
                    for (final p in providers)
                      for (final id in p.models.keys.toList()..sort())
                        if (id.toLowerCase().contains(_search)) (p.name, id),
                  ];
                  return ListView.builder(
                    itemCount: models.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return ListTile(
                          title: Text(tr('Choose automatically')),
                          onTap: () => Navigator.pop(context, (null,)),
                        );
                      }
                      final (provider, id) = models[i - 1];
                      return ListTile(
                        title: Text(id),
                        subtitle: Text(
                          provider,
                          style: theme.textTheme.bodySmall,
                        ),
                        onTap: () =>
                            Navigator.pop(context, ('$provider::$id',)),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }
}
