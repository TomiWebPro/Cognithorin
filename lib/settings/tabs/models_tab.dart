import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../../models/model_browser.dart';
import '../../models/plans_card.dart';
import '../../services/api_service/provider_service.dart';
import '../../services/api_service/models.dart';
import '../test_result_format.dart';

class ModelsTab extends StatelessWidget {
  final List<ProviderRecord> providers;
  final ProviderService providerService;
  final VoidCallback onReload;
  final void Function(ProviderRecord provider) onManageModels;
  /// Writes the backend's `active_models[model]` routing flag via
  /// PUT /providers/{name}. The flag is displayed on each row, so make the row
  /// itself the control instead of forcing a detour through Manage Models.
  final Future<void> Function(String providerName, String modelName, bool active)
      onToggleActive;
  /// Jumps to the Providers tab so a user with no providers can act on the
  /// "add a provider first" hint instead of hitting a dead end: Manage Models
  /// cannot open until a provider record exists (the backend owns models on
  /// the provider record).
  final VoidCallback onOpenProviders;

  /// Opens the list of what the providers offer right now.
  final VoidCallback? onFindModels;
  final Future<void> Function(String providerName, String modelName)? onRemove;

  const ModelsTab({
    super.key,
    required this.providers,
    required this.providerService,
    required this.onReload,
    required this.onManageModels,
    required this.onToggleActive,
    required this.onOpenProviders,
    this.onFindModels,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final modelEntries = <_ModelEntry>[];
    final local = Column(
      key: const ValueKey('local services'),
      mainAxisSize: MainAxisSize.min,
      children: [
        PlansCard(service: providerService, onChanged: onReload),
        LocalServicesCard(service: providerService, onChanged: onReload),
      ],
    );
    for (final p in providers) {
      for (final e in p.models.entries) {
        modelEntries.add(_ModelEntry(
          providerName: p.name,
          modelName: e.key,
          modelId: e.value,
          isActive: p.activeModels[e.key] ?? false,
          // Snapshot of the persisted provider record before any test. The
          // backend's test-model route mutates `active_models` and `is_active`
          // (endpoint/manager.py), so a diagnostic probe needs the pre-test
          // record to restore routing afterwards.
          provider: p,
          providerService: providerService,
          onReload: onReload,
          onToggleActive: onToggleActive,
          onRemove: onRemove,
        ));
      }
    }

    if (modelEntries.isEmpty) {
      // With no providers at all, "Manage models" is a dead end — it can only
      // show a snackbar. Offer a direct route to the Providers tab instead so
      // the user can create the record models live on.
      final noProviders = providers.isEmpty;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: local,
              ),
              const Icon(Icons.smart_toy, size: 48, color: Colors.grey),
              const SizedBox(height: 12),
              Text(noProviders ? tr('No providers configured') : tr('No models configured')),
              const SizedBox(height: 4),
              Text(
                noProviders
                    ? tr('Add a provider, then manage its models')
                    : tr('Add models from a provider'),
                style: const TextStyle(fontSize: 13, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              if (!noProviders && onFindModels != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FilledButton.icon(
                    icon: const Icon(Icons.search, size: 18),
                    label: Text(tr('Find models')),
                    onPressed: onFindModels,
                  ),
                ),
              FilledButton.tonalIcon(
                icon: Icon(noProviders ? Icons.add : Icons.tune, size: 18),
                label: Text(noProviders ? tr('Add Provider') : tr('Manage models')),
                onPressed: () =>
                    noProviders ? onOpenProviders() : _pickProvider(context),
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      children: [
        _ModelList(
          entries: modelEntries,
          local: local,
          onFindModels: onFindModels,
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton(
            heroTag: 'manage_models',
            tooltip: tr('Manage models'),
            onPressed: () => _pickProvider(context),
            child: const Icon(Icons.tune),
          ),
        ),
      ],
    );
  }

  /// Model CRUD (add/remove/edit + the per-model active routing flag) is owned
  /// by the backend's provider record. Open that editor directly from the Models
  /// tab instead of forcing a detour through Providers -> Manage Models.
  void _pickProvider(BuildContext context) {
    if (providers.isEmpty) {
      // The FAB is still reachable while models exist on a stale cache but the
      // provider list came back empty. Take the user where they can fix it
      // rather than leaving them stranded with a snackbar.
      onOpenProviders();
      return;
    }
    if (providers.length == 1) {
      onManageModels(providers.first);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('Manage models — select provider')),
        children: [
          for (final p in providers)
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(ctx);
                onManageModels(p);
              },
              child: Text(tr('{0} ({1} models)', [p.name, p.models.length])),
            ),
        ],
      ),
    );
  }
}

/// The models that were added, with a search over them.
class _ModelList extends StatefulWidget {
  const _ModelList({
    required this.entries,
    required this.local,
    required this.onFindModels,
  });

  final List<_ModelEntry> entries;
  final Widget local;
  final VoidCallback? onFindModels;

  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = _query.text.toLowerCase().split(RegExp(r'\s+'));
    final shown = [
      for (final e in widget.entries)
        if (words.every(
          '${e.providerName} ${e.modelName} ${e.modelId}'
              .toLowerCase()
              .contains,
        ))
          e,
    ];
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      itemCount: shown.length + 1,
      itemBuilder: (context, index) => index > 0
          ? shown[index - 1]
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.local,
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _query,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixIcon: const Icon(Icons.search, size: 20),
                          hintText: tr('Search your models'),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    if (widget.onFindModels != null) ...[
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: widget.onFindModels,
                        child: Text(tr('Find models')),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      tr('Nothing matches.'),
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ModelEntry extends StatefulWidget {
  final String providerName;
  final String modelName;
  final String modelId;
  final bool isActive;
  /// Pre-test snapshot of the whole provider record, used to write the routing
  /// flags back after a diagnostic probe mutates them on the backend.
  final ProviderRecord provider;
  final ProviderService providerService;
  final VoidCallback onReload;
  final Future<void> Function(String providerName, String modelName, bool active)
      onToggleActive;
  final Future<void> Function(String providerName, String modelName)? onRemove;

  _ModelEntry({
    required this.providerName,
    required this.modelName,
    required this.modelId,
    required this.isActive,
    required this.provider,
    required this.providerService,
    required this.onReload,
    required this.onToggleActive,
    required this.onRemove,
  }) : super(key: ValueKey((providerName, modelName)));

  @override
  State<_ModelEntry> createState() => _ModelEntryState();
}

class _ModelEntryState extends State<_ModelEntry> {
  late bool _active;
  bool _testing = false;
  /// While a toggle PUT is in flight the optimistic value is the source of
  /// truth. The parent only refreshes `widget.isActive` from the server *after*
  /// the PUT resolves, so an unrelated rebuild in the meantime (tab switch,
  /// monitoring tick, another row's toggle) would otherwise feed the stale
  /// value back through [didUpdateWidget] and visibly revert the switch before
  /// it snaps forward again. Guard the reset until the write settles.
  bool _togglePending = false;

  @override
  void initState() {
    super.initState();
    _active = widget.isActive;
  }

  @override
  void didUpdateWidget(_ModelEntry old) {
    super.didUpdateWidget(old);
    if (!_togglePending) _active = widget.isActive;
  }

  /// Flips the persisted `active_models` routing flag. Availability from a
  /// test is diagnostic only; activation is an explicit user choice. The
  /// optimistic flip is reverted if the backend write fails.
  Future<void> _toggleActive() async {
    if (_togglePending) return;
    final next = !_active;
    setState(() {
      _active = next;
      _togglePending = true;
    });
    try {
      await widget.onToggleActive(widget.providerName, widget.modelName, next);
      // The parent refetches from the server on success; leave the optimistic
      // value in place and let [didUpdateWidget] adopt the confirmed one.
      if (mounted) setState(() => _togglePending = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _active = !next;
        _togglePending = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  Future<void> _test() async {
    // Capture the routing state before probing. POST /providers/{name}/
    // test-model/{model} does not just measure availability: it persists
    // `active_models[model] = available` and recomputes the provider-level
    // `is_active` (endpoint/manager.py). Reloading straight from the server
    // after a test therefore flipped the active flag and provider switch from
    // what the user had explicitly configured — even though this button is a
    // diagnostic. Keep the snapshot and restore it before the reload.
    final routingSnapshot = widget.provider;
    setState(() => _testing = true);
    try {
      final result = await widget.providerService
          .testModel(widget.providerName, widget.modelName);
      if (!mounted) return;
      final available = parseAvailableFlag(result['available']);
      // Availability is diagnostic only — never overwrite `_active`, which
      // mirrors the persisted `active_models` routing flag. A full-record PUT
      // of the pre-test snapshot restores both the per-model flag and the
      // provider's `is_active`. Best-effort: the probe result is still shown if
      // the restore fails, and the next explicit toggle/reload reconciles.
      // Skip it when a toggle is in flight so we do not clobber that write.
      if (!_togglePending) {
        try {
          await widget.providerService.updateProvider(
              widget.providerName, routingSnapshot);
        } catch (_) {}
      }
      if (!mounted) return;
      widget.onReload();
      // Tolerate a stringified latency from a cached/older payload. `as num`
      // throws on a String inside build(), which would crash the result dialog.
      final latencyText = formatLatencyMs(result['latency_ms']);
      final error = result['error'];
      // POST /providers/{name}/test-model/{model} also reports when the backend
      // last probed this model. Surface it so a result is not read as a
      // brand-new measurement when it is a cached health-check value — the
      // provider-level test dialogs already show this field.
      final lastChecked = result['last_checked']?.toString();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Icon(
            available ? Icons.check_circle : Icons.error,
            color: available ? const Color(0xFF1B5E20) : Theme.of(context).colorScheme.error,
            size: 40,
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(available ? tr('Model OK') : tr('Model failed'),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(tr('Provider: {0}', [widget.providerName])),
              Text(tr('Model: {0} ({1})', [widget.modelName, widget.modelId])),
              if (lastChecked != null && lastChecked.isNotEmpty)
                Text(tr('Last checked: {0}', [lastChecked]),
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              if (latencyText != null) Text(tr('Latency: {0}', [latencyText])),
              if (result['output_tokens'] != null)
                Text(tr('Output tokens: {0}', [result['output_tokens']])),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error.toString(),
                      style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error)),
                ),
            ],
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK'))),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: IconButton(
          icon: Icon(
            _active ? Icons.check_circle : Icons.radio_button_unchecked,
            // Raw green only reaches ~2.5:1 as a meaningful state signal
            // (VUX31-03); same AA green as the agents list.
            color: _active
                ? const Color(0xFF1B5E20)
                : theme.colorScheme.outline,
            size: 20,
          ),
          tooltip: _active
              ? tr('Active model — tap to deactivate')
              : tr('Inactive model — tap to activate'),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          onPressed: _toggleActive,
        ),
        title: Text(widget.modelName, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          '${widget.providerName}  |  ${widget.modelId}',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onRemove != null)
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                tooltip: tr('Remove {0}', [widget.modelName]),
                onPressed: () =>
                    widget.onRemove!(widget.providerName, widget.modelName),
              ),
            IconButton(
              icon: _testing
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.wifi_find, size: 20),
              tooltip: tr('Test connection'),
              onPressed: _testing ? null : _test,
            ),
          ],
        ),
      ),
    );
  }
}
