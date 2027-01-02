import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../services/api_service/models.dart';
import '../services/api_service/provider_service.dart';
import 'test_result_format.dart';

class ModelManagementScreen extends StatefulWidget {
  final String providerName;
  final Map<String, String> models;
  final Map<String, bool> activeModels;
  /// Snapshot of the persisted provider record. The backend's test-model route
  /// writes the probe result into `active_models` and recomputes `is_active`
  /// (endpoint/manager.py), so a diagnostic test needs the pre-test record to
  /// restore routing afterwards — this screen only previews edits locally and
  /// the user may cancel without saving.
  final ProviderRecord provider;
  final ProviderService providerService;
  final Future<void> Function(
    String name,
    Map<String, String> models,
    Map<String, bool> activeModels,
  ) onSave;

  const ModelManagementScreen({
    super.key,
    required this.providerName,
    required this.models,
    required this.activeModels,
    required this.provider,
    required this.providerService,
    required this.onSave,
  });

  @override
  State<ModelManagementScreen> createState() => _ModelManagementScreenState();
}

class _ModelManagementScreenState extends State<ModelManagementScreen> {
  late List<_ModelEntry> _entries;
  late Map<String, bool> _activeModels;

  bool _saving = false;
  String? _testingModel;
  // Test availability is diagnostic only. It must stay separate from
  // `_activeModels` (the persisted routing flag written by PUT /providers) —
  // conflating the two silently changes which model agent requests use.
  final Map<String, bool> _testResults = {};

  @override
  void initState() {
    super.initState();
    _entries = widget.models.entries
        .map((e) => _ModelEntry(label: e.key, value: e.value))
        .toList();
    _activeModels = Map.from(widget.activeModels);
  }

  Future<void> _save() async {
    // The backend stores models as a name -> id map, and the per-model routing
    // flag (`active_models`) is keyed by the same name. Read the controllers
    // (the live source of truth for the text fields), normalise whitespace and
    // reject blank / duplicate names before persisting: otherwise a blank name
    // becomes an unusable `provider::` model ref, and a duplicate name silently
    // collapses two rows and drops one of their activation flags.
    final models = <String, String>{};
    final activeModels = <String, bool>{};
    for (final entry in _entries) {
      final name = entry.labelCtrl.text.trim();
      final id = entry.valueCtrl.text.trim();
      if (name.isEmpty) {
        _showError(tr('Every model needs a name'));
        return;
      }
      if (id.isEmpty) {
        _showError(tr('Model "{0}" needs a model ID', [name]));
        return;
      }
      if (models.containsKey(name)) {
        _showError(tr('Duplicate model name "{0}"', [name]));
        return;
      }
      models[name] = id;
      if (_activeModels[name] == true) activeModels[name] = true;
    }

    setState(() => _saving = true);
    try {
      await widget.onSave(widget.providerName, models, activeModels);
      if (!mounted) return;
      Navigator.pop(context, {
        'models': models,
        'activeModels': activeModels,
      });
    } catch (e) {
      if (!mounted) return;
      _showError(e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  void _add() {
    setState(() => _entries.add(_ModelEntry(label: '', value: '')));
  }

  @override
  void dispose() {
    // Each row owns two TextEditingControllers. They are plain Dart objects,
    // but every add/remove in this editor creates a row that would otherwise
    // stay reachable only through the widget tree until GC. Release them when
    // the screen closes and when a row is deleted below.
    for (final entry in _entries) {
      entry.dispose();
    }
    super.dispose();
  }

  void _remove(int index) {
    final removed = _entries[index];
    setState(() {
      _entries.removeAt(index);
      _activeModels.remove(removed.label);
      _testResults.remove(removed.label);
    });
    // Defer until after the rebuild that drops this row: disposing while a
    // TextField in the current frame still listens to the controller would
    // notify a widget that is about to be unmounted.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => removed.dispose());
  }

  /// Writes the backend's `active_models[model]` flag. The flag is persisted by
  /// PUT /providers/{name} via _save(); there is no dedicated activation route.
  void _setActive(_ModelEntry entry, bool value) {
    final name = entry.label.trim();
    if (name.isEmpty) return;
    setState(() => _activeModels[name] = value);
  }

  /// Both maps are keyed by model name, so renaming a model has to carry its
  /// activation flag (and any diagnostic test result) over or they would be
  /// silently lost on save.
  void _renameModel(_ModelEntry entry, String value) {
    final newName = value.trim();
    final oldName = entry.label;
    entry.label = newName;
    if (oldName == newName) return;
    final active = _activeModels.remove(oldName);
    if (active != null) _activeModels[newName] = active;
    final tested = _testResults.remove(oldName);
    if (tested != null) _testResults[newName] = tested;
  }

  Future<void> _testModel(_ModelEntry entry) async {
    final name = entry.label.trim();
    if (name.isEmpty) return;
    if (!entry.canTest) {
      // test-model looks the model up by its *persisted* key in the backend's
      // `models` map. A freshly added or renamed row only exists locally until
      // Save writes it, so probing it here is a guaranteed 400 ("Model ... not
      // found") for a model the user can plainly see in the list. The button is
      // disabled for these rows; keep this guard for callers that bypass it.
      _showError(tr('Save this model before testing it'));
      return;
    }
    // POST /providers/{name}/test-model/{model} is not read-only: it persists
    // `active_models[model] = available` and recomputes the provider-level
    // `is_active` (endpoint/manager.py) — even when the probe fails, in which
    // case the model is marked inactive. This screen is an editor whose local
    // `_activeModels` are only written on Save, so restore the pre-test record
    // afterwards. Otherwise a diagnostic probe silently changes which model
    // agents route to, and cancelling the edit leaves that change persisted.
    final service = widget.providerService;
    final providerName = widget.providerName;
    final routingSnapshot = widget.provider;
    setState(() => _testingModel = name);
    try {
      final result = await service.testModel(providerName, name);
      if (!mounted) return;
      final available = parseAvailableFlag(result['available']);
      // Record the diagnostic result without touching the routing flag.
      setState(() => _testResults[name] = available);
      _showTestResult(available, result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _testResults[name] = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } finally {
      // Best-effort: the probe result is still useful if the restore fails.
      // Skip while a save is in flight so this full-record PUT cannot clobber
      // the user's pending Save (which already carries the intended flags).
      if (!_saving) {
        try {
          await service.updateProvider(providerName, routingSnapshot);
        } catch (_) {}
      }
      if (mounted) setState(() => _testingModel = null);
    }
  }

  void _showTestResult(bool available, Map<String, dynamic> result) {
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
            Text(available ? tr('Model OK') : tr('Model failed')),
            // POST /providers/{name}/test-model/{model} reports when the backend
            // last probed this model. Surface it alongside the other diagnostics
            // so a cached health-check value is not read as a fresh measurement,
            // matching the provider-level test dialogs.
            if (result['last_checked'] != null &&
                result['last_checked'].toString().isNotEmpty)
              Text(tr('Last checked: {0}', [result['last_checked']]),
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if (latencyText != null) Text(tr('Latency: {0}', [latencyText])),
            if (result['output_tokens'] != null)
              Text(tr('Output tokens: {0}', [result['output_tokens']])),
            if (result['error'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  result['error'].toString(),
                  style: const TextStyle(fontSize: 13, color: Colors.red),
                ),
              ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('OK')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Models — {0}', [widget.providerName])),
        actions: [
          TextButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save, size: 18),
            label: Text(tr('Save')),
          ),
        ],
      ),
      body: _entries.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tr('No models configured')),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.add),
                    label: Text(tr('Add Model')),
                    onPressed: _add,
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
              itemCount: _entries.length,
              itemBuilder: (context, index) {
                final entry = _entries[index];
                final isActive = _activeModels[entry.label] ?? false;
                final isTesting = _testingModel == entry.label;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Tooltip(
                              message: tr('Active model — route agent requests to it'),
                              child: Switch(
                                value: isActive,
                                onChanged: (v) => _setActive(entry, v),
                                activeTrackColor:
                                    Colors.green.withValues(alpha: 0.4),
                                activeThumbColor: Colors.green,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                padding: EdgeInsets.zero,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: TextField(
                                decoration: InputDecoration(
                                  labelText: tr('Model Name'),
                                  hintText: 'gpt-6.2-sol',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                ),
                                controller: entry.labelCtrl,
                                style: const TextStyle(fontSize: 14),
                                onChanged: (v) => _renameModel(entry, v),
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (!isTesting && _testResults.containsKey(entry.label))
                              Icon(
                                _testResults[entry.label] == true
                                    ? Icons.check_circle
                                    : Icons.error_outline,
                                size: 18,
                                color: _testResults[entry.label] == true
                                    ? Colors.green
                                    : Theme.of(context).colorScheme.error,
                              ),
                            IconButton(
                              icon: isTesting
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.wifi_find, size: 20),
                              // The backend can only probe a name that is
                              // already in its `models` map. Keep the action
                              // unavailable (with a reason) for rows whose
                              // name was added or changed in this unsaved
                              // editor, instead of letting the probe fail with
                              // a confusing 400.
                              tooltip: entry.canTest
                                  ? tr('Test model')
                                  : tr('Save this model before testing it'),
                              onPressed: !isTesting && entry.canTest
                                  ? () => _testModel(entry)
                                  : null,
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.delete,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              onPressed: () => _remove(index),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          decoration: InputDecoration(
                            labelText: tr('Model ID'),
                            hintText: 'openai/gpt-6.2-sol',
                            border: OutlineInputBorder(),
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                          controller: entry.valueCtrl,
                          style: const TextStyle(fontSize: 14),
                          onChanged: (v) => entry.value = v,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'add_model',
        onPressed: _add,
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _ModelEntry {
  String label;
  String value;
  /// The model name as the backend currently stores it. `test-model` resolves
  /// the model by this persisted key, so a row that was just added or renamed
  /// in this editor cannot be probed until Save writes the new name.
  final String persistedName;
  late final TextEditingController labelCtrl;
  late final TextEditingController valueCtrl;

  _ModelEntry({required this.label, required this.value})
      : persistedName = label {
    labelCtrl = TextEditingController(text: label);
    valueCtrl = TextEditingController(text: value);
  }

  /// Whether this row's name still matches what the backend can look up.
  bool get canTest =>
      label.trim().isNotEmpty && label.trim() == persistedName;

  void dispose() {
    labelCtrl.dispose();
    valueCtrl.dispose();
  }
}
