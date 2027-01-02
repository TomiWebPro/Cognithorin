import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import '../dashboard/error_copy.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/catalog.dart';
import '../services/api_service/models.dart';
import '../services/api_service/provider_service.dart';
import '../theme/app_motion.dart';

/// Opens the list of models, with search and filters over what each provider
/// offers right now.
///
/// With [choose] a model is picked for an agent; the result is null when nothing
/// was chosen. A model the provider does not have yet is added on the way.
Future<ModelChoice?> showModelBrowser(
  BuildContext context, {
  required ProviderService service,
  required List<ProviderRecord> providers,
  String? provider,
  bool choose = false,
  String? title,
  String? current,
  bool canUnlink = false,
  List<String> Function(String ref)? usedBy,
  ValueChanged<ProviderRecord>? onChanged,
  ValueChanged<ProviderRecord>? onManual,
}) {
  final body = ModelBrowser(
    service: service,
    providers: providers,
    provider: provider,
    choose: choose,
    title: title,
    current: current,
    canUnlink: canUnlink,
    usedBy: usedBy,
    onChanged: onChanged,
    onManual: onManual,
  );
  return showDialog<ModelChoice>(
    context: context,
    builder: (context) {
      final size = MediaQuery.sizeOf(context);
      if (size.width < 640 || size.height < 560) {
        return Dialog.fullscreen(child: SafeArea(child: body));
      }
      return Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
          child: body,
        ),
      );
    },
  );
}

/// A model picked for an agent: its `provider::model`, empty for "none", and how
/// much text it can hold, if that is known.
class ModelChoice {
  const ModelChoice(this.ref, [this.context]);
  final String ref;
  final int? context;
}

/// The word for what a model makes.
String modelKindLabel(String kind) => switch (kind) {
  'chat' => tr('Chat'),
  'image' => tr('Images'),
  'video' => tr('Video'),
  'audio' => tr('Audio'),
  'embedding' => tr('Embeddings'),
  _ => tr('Other'),
};

/// The word for how large a model is among its siblings.
String? modelTierLabel(String? tier) => switch (tier) {
  'flagship' => tr('Flagship'),
  'second' => tr('2nd flagship'),
  'flash' => 'Flash',
  'flash-lite' => 'Flash-Lite',
  _ => null,
};

/// At most [digits] places, without zeros at the end.
String _plain(double value, int digits) {
  final text = value.toStringAsFixed(digits);
  return text.contains('.') ? text.replaceFirst(RegExp(r'\.?0+$'), '') : text;
}

/// 1000000 as `1M`, 200000 as `200K`.
String shortCount(int value) {
  if (value >= 999500) return '${_plain(value / 1000000, 1)}M';
  if (value >= 1000) return '${_plain(value / 1000, value < 10000 ? 1 : 0)}K';
  return '$value';
}

String _dollars(double value) => '\$${_plain(value, value < .1 ? 3 : 2)}';

class _Entry {
  _Entry(this.provider, this.model, this.key);
  final String provider;
  final CatalogModel model;

  /// Its name at the provider, once it was added.
  final String? key;
  String? get ref => key == null ? null : '$provider::$key';
}

class ModelBrowser extends StatefulWidget {
  const ModelBrowser({
    super.key,
    required this.service,
    required this.providers,
    this.provider,
    this.choose = false,
    this.title,
    this.current,
    this.canUnlink = false,
    this.usedBy,
    this.onChanged,
    this.onManual,
  });

  final ProviderService service;
  final List<ProviderRecord> providers;

  /// Whose offer is shown first; null for the models that were added.
  final String? provider;
  final bool choose, canUnlink;
  final String? title;
  final String? current;

  /// The names of the agents that use a model.
  final List<String> Function(String ref)? usedBy;
  final ValueChanged<ProviderRecord>? onChanged;

  /// Opens the form in which models are written by hand.
  final ValueChanged<ProviderRecord>? onManual;

  @override
  State<ModelBrowser> createState() => _ModelBrowserState();
}

class _ModelBrowserState extends State<ModelBrowser> {
  late final List<ProviderRecord> _providers = [...widget.providers];
  final Map<String, ModelCatalog> _catalogs = {};
  final Map<String, Object> _errors = {};
  final Set<String> _loading = {}, _busy = {};
  final TextEditingController _query = TextEditingController();
  final ScrollController _scroll = ScrollController();
  String? _from, _tier;
  late String? _kind = widget.choose ? 'chat' : null;
  Object? _failed;

  static const _tiers = ['flagship', 'second', 'flash', 'flash-lite'];
  static const _kinds = ['chat', 'image', 'video', 'audio', 'embedding'];

  @override
  void initState() {
    super.initState();
    final asked = widget.provider;
    final has = _providers.any((p) => p.models.isNotEmpty);
    _from = asked ?? (has ? null : _providers.firstOrNull?.name);
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Asks for what is on screen. The own models are shown at once; what the
  /// providers say about them is added when it arrives.
  void _load() {
    for (final p in _providers) {
      if (_from == null ? p.models.isNotEmpty : p.name == _from) {
        unawaited(_read(p.name));
      }
    }
  }

  Future<void> _read(String name) async {
    if (_catalogs.containsKey(name) || !_loading.add(name)) return;
    _errors.remove(name);
    try {
      final catalog = await widget.service.getCatalog(name);
      if (!mounted) return;
      setState(() => _catalogs[name] = catalog);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errors[name] = error);
    } finally {
      _loading.remove(name);
      if (mounted) setState(() {});
    }
  }

  List<_Entry> _entries() {
    final all = <_Entry>[];
    for (final p in _providers) {
      if (_from != null && p.name != _from) continue;
      final catalog = _catalogs[p.name]?.models ?? const <CatalogModel>[];
      if (_from == null) {
        final known = {for (final m in catalog) m.id: m};
        for (final MapEntry(:key, :value) in p.models.entries) {
          final model = known[value] ?? known[key];
          all.add(
            _Entry(p.name, model ?? CatalogModel(id: key, name: key), key),
          );
        }
      } else {
        final keys = {
          for (final MapEntry(:key, :value) in p.models.entries) value: key,
          for (final key in p.models.keys) key: key,
        };
        all.addAll([for (final m in catalog) _Entry(p.name, m, keys[m.id])]);
      }
    }
    return all;
  }

  bool _matches(_Entry e) {
    final m = e.model;
    if (_kind != null && m.kind != _kind) return false;
    if (_tier != null && m.tier != _tier) return false;
    final text = '${m.name} ${m.id} ${e.provider} ${m.description ?? ''}'
        .toLowerCase();
    return _query.text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .every((word) => text.contains(word));
  }

  Future<ProviderRecord?> _change(_Entry e, {required bool add}) async {
    final id = '${e.provider}::${e.model.id}';
    if (!_busy.add(id)) return null;
    setState(() => _failed = null);
    try {
      final record = await widget.service.changeModels(
        e.provider,
        add: [if (add) e.model.id],
        remove: [if (!add) e.key!],
      );
      if (!mounted) return record;
      setState(() {
        final at = _providers.indexWhere((p) => p.name == e.provider);
        if (at >= 0) _providers[at] = record;
      });
      widget.onChanged?.call(record);
      return record;
    } catch (error) {
      if (mounted) setState(() => _failed = error);
      return null;
    } finally {
      _busy.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _pick(_Entry e) async {
    var ref = e.ref;
    if (ref == null) {
      final record = await _change(e, add: true);
      if (record == null) return;
      ref = '${e.provider}::${e.model.id}';
    }
    if (mounted) Navigator.pop(context, ModelChoice(ref, e.model.context));
  }

  Future<void> _remove(_Entry e) async {
    final users = widget.usedBy?.call(e.ref!) ?? const [];
    if (await confirmModelRemoval(context, e.model.name, users) && mounted) {
      await _change(e, add: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = _entries(), shown = all.where(_matches).toList();
    final kinds = {for (final e in all) e.model.kind};
    final tiers = {for (final e in all) e.model.tier};
    final waiting = _loading.isNotEmpty && (_from != null || all.isEmpty);
    final failed = _failed;
    void set(VoidCallback change) {
      setState(change);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }

    Widget chip(String text, bool on, VoidCallback onTap) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(text),
        labelPadding: const EdgeInsets.symmetric(horizontal: 3),
        selected: on,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => onTap(),
      ),
    );
    Widget row(List<Widget> children) => SizedBox(
      height: 44,
      // Without a touch screen the row is dragged with the mouse.
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(
          context,
        ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [for (final c in children) Center(child: c)],
        ),
      ),
    );

    final filters = [
      if (kinds.length > 1 || (_kind != null && !kinds.contains(_kind)))
        for (final kind in _kinds)
          if (kinds.contains(kind) || _kind == kind)
            chip(
              modelKindLabel(kind),
              _kind == kind,
              () => set(() => _kind = _kind == kind ? null : kind),
            ),
      if (tiers.any((t) => t != null))
        for (final tier in _tiers)
          if (tiers.contains(tier) || _tier == tier)
            chip(
              modelTierLabel(tier)!,
              _tier == tier,
              () => set(() => _tier = _tier == tier ? null : tier),
            ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    widget.title ??
                        (widget.choose
                            ? tr('Choose a model')
                            : tr('Find models')),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
              if (widget.canUnlink)
                TextButton(
                  onPressed: () =>
                      Navigator.pop(context, const ModelChoice('')),
                  child: Text(tr('None (unlink)')),
                ),
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: tr('Close'),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: TextField(
            controller: _query,
            onChanged: (_) => set(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 20),
              hintText: tr('Search by name or maker'),
              border: const OutlineInputBorder(),
              suffixIcon: _query.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: tr('Clear search'),
                      onPressed: () => set(_query.clear),
                    ),
            ),
          ),
        ),
        row([
          if (_providers.any((p) => p.models.isNotEmpty))
            chip(tr('Added'), _from == null, () {
              set(() => _from = null);
              _load();
            }),
          for (final p in _providers)
            chip(p.name, _from == p.name, () {
              set(() => _from = p.name);
              _load();
            }),
        ]),
        if (filters.isNotEmpty) row(filters),
        const Divider(height: 1),
        if (failed != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: Text(
              humanErrorCopy(failed),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        Expanded(
          child: waiting
              ? Center(
                  child: CircularProgressIndicator(
                    value: AppMotion.resolvedProgress(context, null),
                  ),
                )
              : shown.isEmpty
              ? _nothing(theme)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _tile(theme, shown[i]),
                ),
        ),
      ],
    );
  }

  Widget _nothing(ThemeData theme) {
    final error = _from == null ? null : _errors[_from];
    final provider = _providers.where((p) => p.name == _from).firstOrNull;
    final old = error is ApiException && error.statusCode == 404;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              error == null
                  ? tr('Nothing matches.')
                  : old
                  ? tr('This server is too old to list models.')
                  : humanErrorCopy(error),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            if (error == null)
              TextButton(
                onPressed: () => setState(() {
                  _query.clear();
                  _kind = _tier = null;
                }),
                child: Text(tr('Show all')),
              )
            else ...[
              if (!old)
                TextButton(
                  onPressed: () => setState(_load),
                  child: Text(tr('Retry')),
                ),
              if (widget.onManual != null && provider != null)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onManual!(provider);
                  },
                  child: Text(tr('Write models by hand')),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(ThemeData theme, _Entry e) {
    final m = e.model, tier = modelTierLabel(m.tier);
    final added = e.key != null, now = added && e.ref == widget.current;
    final usable = m.usable && m.kind == 'chat' || added;
    final busy = _busy.contains('${e.provider}::${m.id}');
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final facts = [
      if (_from == null) e.provider,
      if (m.kind != 'chat') modelKindLabel(m.kind),
      if (m.context case final int context)
        tr('{0} context', [shortCount(context)]),
      if (m.free)
        tr('free')
      else if (m.input != null && m.output != null)
        tr('{0} in, {1} out per million tokens', [
          _dollars(m.input!),
          _dollars(m.output!),
        ]),
      if (!usable) tr('not for agents'),
    ];
    final Widget trailing;
    if (busy) {
      trailing = SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          value: AppMotion.resolvedProgress(context, null),
        ),
      );
    } else if (widget.choose) {
      trailing = Icon(now ? Icons.check : null, size: 20);
    } else if (added) {
      trailing = IconButton(
        icon: const Icon(Icons.check_circle, size: 22),
        color: theme.colorScheme.primary,
        tooltip: tr('Remove {0}', [m.name]),
        onPressed: () => _remove(e),
      );
    } else {
      trailing = IconButton(
        icon: const Icon(Icons.add_circle_outline, size: 22),
        tooltip: tr('Add {0}', [m.name]),
        onPressed: usable ? () => _change(e, add: true) : null,
      );
    }
    return ListTile(
      enabled: usable,
      selected: now,
      contentPadding: EdgeInsetsDirectional.fromSTEB(
        20,
        2,
        widget.choose ? 20 : 8,
        2,
      ),
      onTap: !usable || busy
          ? null
          : widget.choose
          ? () => _pick(e)
          : added
          ? null
          : () => _change(e, add: true),
      title: Row(
        children: [
          Flexible(
            child: Text(
              m.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (tier != null) ...[
            const SizedBox(width: 10),
            Text(tier, style: quiet),
          ],
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.description case final String text)
            Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          Text(
            facts.isEmpty ? m.id : facts.join('  ·  '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: quiet,
          ),
        ],
      ),
      trailing: trailing,
    );
  }
}

/// Asks before a model is taken away from agents that use it. Without such an
/// agent nothing is lost, as it can be added again at any time.
Future<bool> confirmModelRemoval(
  BuildContext context,
  String model,
  List<String> users,
) async {
  if (users.isEmpty) return true;
  final sure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Remove {0}?', [model])),
      content: Text(
        tr('Used by {0}, who cannot work until another model is chosen.', [
          users.join(', '),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Remove')),
        ),
      ],
    ),
  );
  return sure ?? false;
}

/// The programs on the backend's computer, with a button for those whose models
/// can answer agents. Nothing is shown when there are none or none may be asked.
class LocalServicesCard extends StatefulWidget {
  const LocalServicesCard({
    super.key,
    required this.service,
    required this.onChanged,
  });

  final ProviderService service;
  final VoidCallback onChanged;

  @override
  State<LocalServicesCard> createState() => _LocalServicesCardState();
}

class _LocalServicesCardState extends State<LocalServicesCard> {
  List<LocalService> _found = const [];
  String? _busy;
  Object? _failed;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    try {
      final found = await widget.service.getLocalServices();
      if (mounted) setState(() => _found = found);
    } catch (error) {
      // Older servers do not know the question, and not everyone may ask it.
      debugPrint('No list of local programs: $error');
    }
  }

  Future<void> _connect(LocalService s) async {
    setState(() {
      _busy = s.id;
      _failed = null;
    });
    try {
      await widget.service.connectLocalService(s.id);
      widget.onChanged();
      await _look();
    } catch (error) {
      if (mounted) setState(() => _failed = error);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_found.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context), failed = _failed;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Running on this computer'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final s in _found)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.label, style: theme.textTheme.bodyMedium),
                          Text(_about(s), style: quiet),
                        ],
                      ),
                    ),
                    if (s.connectable &&
                        s.models.any((m) => !s.added.contains(m)))
                      TextButton(
                        onPressed: _busy == null ? () => _connect(s) : null,
                        child: Text(
                          s.provider == null
                              ? tr('Connect')
                              : tr('Add new models'),
                        ),
                      )
                    else
                      const SizedBox(height: 40),
                  ],
                ),
              ),
            if (failed != null)
              Text(
                humanErrorCopy(failed),
                style: quiet?.copyWith(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }

  String _about(LocalService s) {
    if (s.connectable) {
      return s.models.isEmpty
          ? tr('No models installed yet')
          : tr('{0} {0|model|models}', [s.models.length]);
    }
    if (s.tasks.contains('draw')) return tr('Agents can draw with it');
    if (s.tasks.contains('speak')) return tr('Agents can speak with it');
    return tr('Shown in Cogito, not used by agents yet');
  }
}
