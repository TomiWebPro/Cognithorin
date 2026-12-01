import 'package:flutter/material.dart';
import '../../services/api_service/models.dart';
import '../../services/api_service/provider_service.dart';
import '../test_result_format.dart';

class ProvidersTab extends StatelessWidget {
  final List<ProviderRecord> providers;
  final Future<void> Function(String name) onDelete;
  final void Function(ProviderRecord) onEdit;
  final VoidCallback onAdd;
  final void Function(ProviderRecord) onManageModels;
  /// Flips the backend's `is_active` router flag on a provider record. The flag
  /// used to be reachable only by opening the full Edit form, leaving the list
  /// (which already explains the backend's routing rule) with no way to act on
  /// it. See [_toggleProviderActive] in SettingsScreen for the persisted write.
  final Future<void> Function(ProviderRecord provider, bool active)?
      onToggleActive;
  /// Flips the backend's `is_streaming` router flag on a provider record. The
  /// flag decides whether HttpProvider parses the response as an SSE stream or
  /// a single JSON body, but used to be reachable only through the full Edit
  /// form. Surface it beside the other routing controls in this list. See
  /// [_toggleProviderStreaming] in SettingsScreen for the persisted write.
  final Future<void> Function(ProviderRecord provider, bool streaming)?
      onToggleStreaming;
  final ProviderService? providerService;

  const ProvidersTab({
    super.key,
    required this.providers,
    required this.onDelete,
    required this.onEdit,
    required this.onAdd,
    required this.onManageModels,
    this.onToggleActive,
    this.onToggleStreaming,
    this.providerService,
  });

  /// Mirrors endpoint/database.py::get_active_provider, the backend router's
  /// selection rule: the first provider **by name** with a truthy active_models
  /// value wins; only if none has an active model does the first provider with
  /// is_active=1 win. The list used to paint a green check on *every* provider
  /// with active models or is_active, suggesting traffic was split across them
  /// when the backend actually routes chat requests through exactly one. Name
  /// the real selection so the routing state the backend exposes is not
  /// misrepresented — including the "several marked active" case, where the
  /// first name silently wins.
  static ProviderRecord? _activeRouterProvider(List<ProviderRecord> providers) {
    final byName = [...providers]..sort((a, b) => a.name.compareTo(b.name));
    for (final p in byName) {
      if (p.activeModels.values.any((v) => v)) return p;
    }
    for (final p in byName) {
      if (p.isActive) return p;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (providers.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('No providers configured'),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add Provider'),
              onPressed: onAdd,
            ),
          ],
        ),
      );
    }
    final activeRouterProvider = _activeRouterProvider(providers);
    final activeRouter = activeRouterProvider?.name;
    // The info card explains the backend's routing rule but used to be a dead
    // end: it named the active router without offering any way to change it,
    // so the user had to hunt for the Models editor on some other tab. Reuse
    // the screen's existing onManageModels callback to make the capability
    // reachable right here. When nothing is active, target the first provider
    // so the user can activate a model and thereby set the router at all.
    final routerTarget = activeRouterProvider ?? providers.first;
    // get_active_provider() selects the provider because one of its
    // active_models is set. Name that model too — without it the card says
    // which provider routes but not which of its models actually wins.
    final activeModelNames = activeRouterProvider?.activeModels.entries
            .where((e) => e.value)
            .map((e) => e.key)
            .toList() ??
        const <String>[];
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
          itemCount: providers.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.alt_route,
                          size: 18, color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeRouter == null
                                  ? 'No active router — agent requests fall '
                                      'back to the first provider in the '
                                      'backend list.'
                                  : 'Active router: $activeRouter. The backend '
                                      'routes through the first provider with '
                                      'an active model (or marked active), by '
                                      'name.',
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (activeModelNames.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  'Active model'
                                  '${activeModelNames.length == 1 ? '' : 's'}: '
                                  '${activeModelNames.join(', ')}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.green),
                                ),
                              ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => onManageModels(routerTarget),
                                icon: const Icon(Icons.tune, size: 16),
                                label: Text(activeRouter == null
                                    ? 'Choose a model'
                                    : 'Manage routing'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            final p = providers[index - 1];
            final isActiveRouter = p.name == activeRouter;
            final anyActive = p.activeModels.values.any((v) => v);
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: Icon(
                  isActiveRouter ? Icons.check_circle : Icons.cloud,
                  color: isActiveRouter ? Colors.green : null,
                ),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(p.name,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    if (isActiveRouter) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('ACTIVE',
                            style: TextStyle(
                                fontSize: 10,
                                color: Colors.green,
                                fontWeight: FontWeight.w600)),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  '${p.baseUrl}${p.endpointPath}\n'
                  'Auth: ${p.authType} | Models: ${p.models.length}'
                  ' | Streaming: ${p.isStreaming ? 'on' : 'off'}'
                  '${!isActiveRouter && (anyActive || p.isActive) ? ' | Marked active, not selected' : ''}',
                  style: const TextStyle(fontSize: 12),
                ),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(
                  onSelected: (action) {
                    switch (action) {
                      case 'edit':
                        onEdit(p);
                      case 'models':
                        onManageModels(p);
                      case 'test':
                        _testProvider(context, p);
                      case 'toggle-active':
                        onToggleActive?.call(p, !p.isActive);
                      case 'toggle-streaming':
                        onToggleStreaming?.call(p, !p.isStreaming);
                      case 'delete':
                        _confirmDelete(context, p.name);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    const PopupMenuItem(value: 'models', child: Text('Manage Models')),
                    const PopupMenuItem(value: 'test', child: Text('Test')),
                    PopupMenuItem(
                      value: 'toggle-active',
                      child: Text(p.isActive
                          ? 'Clear active flag'
                          : 'Mark as active router'),
                    ),
                    PopupMenuItem(
                      value: 'toggle-streaming',
                      child: Text(p.isStreaming
                          ? 'Disable streaming'
                          : 'Enable streaming'),
                    ),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ),
            );
          },
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton(
            heroTag: 'add_provider',
            tooltip: 'Add provider',
            onPressed: onAdd,
            child: const Icon(Icons.add),
          ),
        ),
      ],
    );
  }

  void _testProvider(BuildContext context, ProviderRecord provider) async {
    final service = providerService;
    if (service == null || !context.mounted) return;

    // The backend's POST /providers/{name}/test returns `last_checked`, the
    // timestamp of its last health probe. Keep the progress dialog alive
    // through the await so the result can surface that value.
    //
    // The progress dialog is non-dismissible and popped through its *own*
    // context. The old code did Navigator.of(context).pop() after the await:
    // if the barrier was tapped while the request was in flight, that pop
    // closed whatever route was then on top (even the Settings screen), and
    // a disposed widget returned early leaving a stuck spinner.
    BuildContext? progressCtx;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        progressCtx = ctx;
        return AlertDialog(
          title: const Text('Testing Provider...'),
          content: const SizedBox(
            height: 60,
            child: Center(child: CircularProgressIndicator()),
          ),
        );
      },
    );

    void closeProgress() {
      final ctx = progressCtx;
      if (ctx != null && ctx.mounted) Navigator.of(ctx).pop();
    }

    try {
      final result = await service.testProvider(provider.name);
      closeProgress();
      if (!context.mounted) return;
      final available = parseAvailableFlag(result['available']);
      final lastChecked = result['last_checked']?.toString();
      // Tolerate a stringified latency from a cached/older payload. `as num`
      // throws on a String inside build(), which would crash the result dialog.
      final latencyText = formatLatencyMs(result['latency_ms']);

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Icon(
            available ? Icons.check_circle : Icons.error,
            color: available ? Colors.green : Colors.red,
            size: 40,
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(available ? 'Provider OK' : 'Provider failed',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text('Provider: ${provider.name}'),
              if (lastChecked != null && lastChecked.isNotEmpty)
                Text('Last checked: $lastChecked',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              if (latencyText != null) Text('Latency: $latencyText'),
              if (result['error'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(result['error'].toString(),
                      style: const TextStyle(fontSize: 13, color: Colors.red)),
                ),
            ],
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
    } catch (e) {
      closeProgress();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Test failed: $e')),
      );
    }
  }

  void _confirmDelete(BuildContext context, String name) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Provider'),
        content: Text('Are you sure you want to delete "$name"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              onDelete(name);
            },
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}
