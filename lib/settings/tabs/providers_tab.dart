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
  final ProviderService? providerService;

  const ProvidersTab({
    super.key,
    required this.providers,
    required this.onDelete,
    required this.onEdit,
    required this.onAdd,
    required this.onManageModels,
    this.providerService,
  });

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
    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
          itemCount: providers.length,
          itemBuilder: (context, index) {
            final p = providers[index];
            final anyActive = p.activeModels.values.any((v) => v);
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: Icon(
                  anyActive || p.isActive ? Icons.check_circle : Icons.cloud,
                  color: anyActive || p.isActive ? Colors.green : null,
                ),
                title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  '${p.baseUrl}${p.endpointPath}\n'
                  'Auth: ${p.authType} | Models: ${p.models.length}',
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
                      case 'delete':
                        _confirmDelete(context, p.name);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    const PopupMenuItem(value: 'models', child: Text('Manage Models')),
                    const PopupMenuItem(value: 'test', child: Text('Test')),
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
