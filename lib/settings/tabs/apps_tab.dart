import 'dart:convert';

import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../../capabilities/browser/capability_lifecycle.dart';
import '../../capabilities/browser/capability_state_badge.dart';
import '../../capabilities/browser/capability_state_chip.dart';
import '../../capabilities/browser/config_readiness.dart';
import '../../capabilities/browser/config_readiness_chip.dart';
import '../../capabilities/browser/config_readiness_notice.dart';
import '../../capabilities/browser/no_settings_dialog.dart';
import '../../capabilities/browser/uninstall_impact.dart';
import '../../capabilities/browser/missing_sources.dart';
import '../../capabilities/browser/update_gap.dart';
import '../../capabilities/browser/update_gap_notice.dart';
import '../../capabilities/browser/inactive_settings_notice.dart';
import '../../capabilities/browser/install_outcome.dart';
import '../../capabilities/browser/settings_apply_state.dart';
import '../../services/api_service/api_client.dart';
import '../../services/cancel_token.dart';
import '../../services/api_service/app_service.dart';
import '../../services/api_service/models.dart';
import '../../services/cache_service.dart';
import '../../reuseable_widgets/shimmer_widget.dart';
import '../agent_section_nav.dart';
import '../app_form_screen.dart';
import '../app_groups.dart';
import '../app_sets_card.dart';
import '../test_result_format.dart';

class AppsTab extends StatefulWidget {
  final ApiClient apiClient;
  final AppService appService;
  final List<AgentRecord> agents;
  final VoidCallback onRefresh;
  /// Agent to select initially in the Open Tabs card, e.g. handed over from
  /// the Agents tab.
  final String? initialAgentId;
  /// Changes on every hand-off so a repeat selection re-focuses the card.
  final int focusToken;
  /// Reused by [AgentSectionNav] to jump to a sibling agent-data tab. The
  /// Notes/Diary/Alarms tabs all offer this bar; Apps is an agent-data tab too,
  /// so without it there is no way to reach an agent's other sections from here
  /// without bouncing back through Agents first.
  final void Function(String agentId, String section)? onOpenAgentSection;
  /// Jumps to the Agents tab (index 3 in SettingsScreen). Apps are installed
  /// per agent, but the registry is global so this tab still has content with
  /// no agents. The per-app "No agents to install on" hint used to be a dead
  /// end — like Notes/Diary/Alarms, offer a direct way to create one.
  final VoidCallback? onOpenAgents;

  const AppsTab({
    super.key,
    required this.apiClient,
    required this.appService,
    required this.agents,
    required this.onRefresh,
    this.initialAgentId,
    this.focusToken = 0,
    this.onOpenAgentSection,
    this.onOpenAgents,
  });

  @override
  State<AppsTab> createState() => _AppsTabState();
}

class _AppsTabState extends State<AppsTab> {
  final DataCache _cache = DataCache.instance;
  List<AppRecord> _apps = [];
  List<AppGroup> _groups = const [];
  final Set<String> _openGroups = {};
  Map<String, List<AgentAppRecord>> _agentApps = {};
  bool _loading = true;
  final Set<String> _togglingApps = {};

  /// Counts installs and removals, so the list of enabled apps reloads.
  int _installsChanged = 0;

  /// The tab-wide agent selection, shared by the AgentSectionNav bar and the
  /// two agent-scoped cards below it. The cards used to own independent
  /// dropdowns while the nav bar stayed pinned to the hand-off agent, so after
  /// changing a card's dropdown a nav chip opened a *different* agent's data —
  /// the only AgentSectionNav host that did not use its live selection (the
  /// Notes/Diary/Alarms tabs all pass `_selectedAgentId`). Lift the selection
  /// here so all three views stay in sync no matter which dropdown is used.
  String? _selectedAgentId;

  @override
  void initState() {
    super.initState();
    if (widget.agents.isNotEmpty) {
      _selectedAgentId = widget.initialAgentId ?? widget.agents.first.agentId;
    }
    _tryLoadFromCache();
    _fullLoad();
  }

  @override
  void didUpdateWidget(AppsTab old) {
    super.didUpdateWidget(old);
    final requested = widget.initialAgentId;
    // A hand-off from another tab re-focuses this view. Follow it when the
    // focus token changed or the requested agent changed, but only if that
    // agent still exists (a stale id would re-point to a missing selection).
    final handoff = requested != null &&
        (widget.focusToken != old.focusToken ||
            requested != old.initialAgentId) &&
        widget.agents.any((a) => a.agentId == requested) &&
        _selectedAgentId != requested;
    // An agent can be deleted from the Agents tab without a hand-off. Repoint
    // before build runs so the nav bar and both dropdowns never hold an id that
    // is no longer among their items.
    final stale = _selectedAgentId != null &&
        !widget.agents.any((a) => a.agentId == _selectedAgentId);
    final missing = _selectedAgentId == null && widget.agents.isNotEmpty;
    if (!handoff && !stale && !missing) return;
    setState(() {
      _selectedAgentId = widget.agents.isEmpty
          ? null
          : (widget.agents.any((a) => a.agentId == requested))
              ? requested
              : widget.agents.first.agentId;
    });
  }

  /// Called by either card's dropdown so the nav bar and the sibling card
  /// follow the agent the user just selected.
  void _onAgentChanged(String agentId) {
    if (_selectedAgentId == agentId) return;
    setState(() => _selectedAgentId = agentId);
  }

  void _onSetAdded(int count) {
    setState(() => _installsChanged++);
    _showSuccess(tr('Added {0} {0|app|apps}', [count]));
    _backgroundRefresh();
  }

  void _tryLoadFromCache() {
    final cachedApps = _cache.get<List<AppRecord>>('apps:all');
    if (cachedApps != null) {
      setState(() {
        _apps = cachedApps;
        _loading = false;
      });
    }
  }

  Future<void> _fullLoad() async {
    setState(() => _loading = true);
    try {
      await _refreshData();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _backgroundRefresh() async {
    try {
      await _refreshData();
    } catch (_) {}
  }

  Future<void> _refreshData() async {
    final apps = await widget.appService.getApps(all: true);
    _cache.set('apps:all', apps, group: 'apps');

    final agentApps = <String, List<AgentAppRecord>>{};
    var groups = _groups;
    final futures = <Future<void>>[
      // An older backend has no groups; the list is then a plain one.
      () async {
        try {
          groups = await widget.appService.getAppGroups();
        } catch (_) {}
      }(),
    ];
    for (final agent in widget.agents) {
      futures.add(() async {
        try {
          agentApps[agent.agentId] = await widget.appService.getAgentApps(agent.agentId);
        } catch (_) {
          agentApps[agent.agentId] = [];
        }
      }());
    }
    await Future.wait(futures);

    if (!mounted) return;
    setState(() {
      _apps = apps;
      _groups = groups;
      _agentApps = agentApps;
    });
  }

  void _updateLocalAppState(String agentId, String appId, bool enabled) {
    final apps = _agentApps[agentId];
    if (apps == null) return;
    final idx = apps.indexWhere((a) => a.appId == appId);
    if (idx < 0) return;
    final old = apps[idx];
    apps[idx] = AgentAppRecord(
      id: old.id,
      agentId: old.agentId,
      appId: old.appId,
      isEnabled: enabled,
      config: old.config,
      installedAt: old.installedAt,
      updatedAt: old.updatedAt,
    );
  }

  /// GET /apps (and /apps/all) returns `created_at` and `updated_at` on every
  /// registry record, but the Apps detail dialog was the last data view still
  /// hiding its backend timestamps (Notes, Alarms, Diary and Agents already
  /// surface theirs). Render them defensively: a null/absent value (e.g. from an
  /// older cached payload) shows a dash, and an unparseable timestamp is echoed
  /// verbatim rather than blanked — the same rule the other tabs use.
  static String _formatTimestamp(dynamic value) {
    final raw = value?.toString() ?? '';
    if (raw.isEmpty) return '-';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final y = parsed.year.toString().padLeft(4, '0');
    final mo = parsed.month.toString().padLeft(2, '0');
    final d = parsed.day.toString().padLeft(2, '0');
    final h = parsed.hour.toString().padLeft(2, '0');
    final mi = parsed.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d  $h:$mi';
  }

  /// Reads a config-schema / manifest list attribute defensively. Both GET
  /// /apps/all (each app's `manifest` JSON blob) and GET
  /// /apps/{app_id}/config-schema proxy the manifest's `config_schema` verbatim
  /// — the routers do no validation — so a custom app — or a cached/stale
  /// record — can carry a non-list `parameters`, `outputs` or `config_schema`.
  /// `as List<dynamic>?` throws a TypeError on a wrong type rather than
  /// yielding null: in the Details dialog that runs synchronously in the
  /// button's onPressed with no enclosing catch and takes down the whole
  /// Settings screen, while in the fresh-read callers a thrown TypeError was
  /// swallowed by a broad catch and silently fell back to the *stale* cached
  /// manifest, defeating the authoritative read. Return an empty list for
  /// anything that is not a real List.
  static List<dynamic> _schemaList(dynamic value) =>
      value is List ? value : const <dynamic>[];

  /// Renders one entry of a manifest's parameters/outputs/config_schema list.
  /// Its elements are unvalidated manifest JSON, so a non-Map entry must not
  /// throw while the Details dialog builds — the existing [_schemaText] and
  /// [_schemaRequired] helpers normalise every attribute through a `Map` check.
  static String _manifestEntryLine(dynamic entry) {
    final name = _schemaText(entry, 'name');
    final type = _schemaText(entry, 'type');
    final description = _schemaText(entry, 'description');
    final required = _schemaRequired(entry) ? ' *' : '';
    return '  $name ($type)$required'
        '${description.isEmpty ? '' : ' — $description'}';
  }

  void _showAppDetails(AppRecord app) {
    Map<String, dynamic> manifest = {};
    if (app.manifest != null && app.manifest!.isNotEmpty) {
      try {
        manifest = jsonDecode(app.manifest!) as Map<String, dynamic>;
      } catch (_) {}
    }
    final params = _schemaList(manifest['parameters']);
    final outputs = _schemaList(manifest['outputs']);
    final configSchema = _schemaList(manifest['config_schema']);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: [
              _detailRow(tr('App ID'), app.appId),
              _detailRow(tr('Name'), app.name),
              _detailRow(tr('Description'), app.description),
              _detailRow(tr('Version'), app.version),
              _detailRow(tr('Author'), app.author),
              _detailRow(tr('Type'), app.type),
              _detailRow(tr('Available'), app.isAvailable ? tr('Yes') : tr('No')),
              _detailRow(tr('Requires Confirm'), app.requiresConfirmation ? tr('Yes') : tr('No')),
              _detailRow(tr('Timeout'), '${app.timeoutSeconds}s'),
              _detailRow(tr('Directory'), app.directory ?? '\u2014'),
              // Both timestamps are returned by GET /apps. The creation and
              // update times had no surface anywhere in the Apps tab; render
              // them alongside the other registry fields, matching the Notes,
              // Alarms, Diary and Agents tabs' timestamp style.
              _detailRow(tr('Created'), _formatTimestamp(app.createdAt)),
              _detailRow(tr('Updated'), _formatTimestamp(app.updatedAt)),
              if (params.isNotEmpty) ...[
                const Divider(),
                Text(tr('Parameters ({0})', [params.length]),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ...params.map((p) => Text(
                      _manifestEntryLine(p),
                      style: const TextStyle(fontSize: 12),
                    )),
              ],
              if (outputs.isNotEmpty) ...[
                const Divider(),
                Text(tr('Outputs ({0})', [outputs.length]),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ...outputs.map((o) => Text(
                      _manifestEntryLine(o),
                      style: const TextStyle(fontSize: 12),
                    )),
              ],
              if (configSchema.isNotEmpty) ...[
                const Divider(),
                Text(tr('Config Schema ({0})', [configSchema.length]),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ...configSchema.map((c) => Text(
                      _manifestEntryLine(c),
                      style: const TextStyle(fontSize: 12),
                    )),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Close'))),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
          Flexible(child: Text(value, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }

  /// Reads the authoritative installation record from the backend's
  /// single-entity capability (GET /agents/{agent_id}/apps/{app_id}) before the
  /// Configure dialog is seeded from it. `_agentApps` is loaded once per session
  /// via the bulk GET /agents/{id}/apps and only refreshed on an explicit
  /// reload, so an installation's `config` changed in another session (or by
  /// another process) left the cached row stale — the Configure dialog showed
  /// the old values and, on Save, PUT them straight back, silently clobbering
  /// the newer config. Refresh first, seed the editor from the fresh record,
  /// and fold it into `_agentApps` so the in-memory list agrees. Best-effort: a
  /// failed lookup keeps the cached row as a usable fallback (the dialog still
  /// works offline / during a backend blip). Both ids are stable on edit.
  Future<AgentAppRecord> _freshAgentAppForConfig(
      String agentId, String appId, AgentAppRecord cached) async {
    try {
      final fresh = await widget.appService.getAgentApp(agentId, appId);
      if (mounted) {
        final apps = _agentApps[agentId];
        final idx = apps?.indexWhere((a) => a.appId == appId) ?? -1;
        if (idx >= 0) setState(() => apps![idx] = fresh);
      }
      return fresh;
    } catch (_) {
      return cached;
    }
  }

  /// Exposes the backend's GET /apps/{app_id}/config-schema endpoint so the
  /// Configure dialog reflects the live manifest even when the cached /apps/all
  /// record is stale. Falls back to the cached manifest's config_schema if the
  /// endpoint is unavailable or returns nothing.
  Future<void> _configureApp(
      AgentRecord agent, AgentAppRecord installed, AppRecord app) async {
    // Seed the values from the backend's live installation record, not the
    // cached list row (see [_freshAgentAppForConfig]). The schema refresh below
    // only covers the manifest; the stored values need their own fresh read.
    final fresh = await _freshAgentAppForConfig(
        agent.agentId, app.appId, installed);
    if (!mounted) return;
    List<dynamic> configSchema = _manifestConfigSchema(app);
    try {
      final data =
          await widget.apiClient.get('/apps/${app.appId}/config-schema');
      // The router returns the manifest's `config_schema` unvalidated. Read it
      // through [_schemaList] so a malformed (non-list) value cannot throw a
      // TypeError that the broad catch would swallow, silently leaving the
      // stale manifest-derived schema in place of the authoritative one.
      final fetched = _schemaList(data['config_schema']);
      if (fetched.isNotEmpty) configSchema = fetched;
    } catch (_) {
      // Keep the manifest-derived schema as fallback.
    }
    if (!mounted) return;
    // A disabled installation's settings are stored and editable but not in
    // effect. Reuse the same lifecycle the state badge resolved so the dialog
    // cannot claim a different truth than the row it was opened from. The
    // install-with-config path passes the default (active) state instead: a
    // pre-install placeholder is not yet a disabled installation.
    final applyState = inspectSettingsApplyState(
      resolveCapabilityLifecycle(app, fresh),
    );
    _openConfigDialog(agent, fresh, app, configSchema,
        applyState: applyState);
  }

  List<dynamic> _manifestConfigSchema(AppRecord app) {
    if (app.manifest == null || app.manifest!.isEmpty) return const [];
    try {
      final manifest = jsonDecode(app.manifest!);
      if (manifest is! Map) return const [];
      return _schemaList(manifest['config_schema']);
    } catch (_) {
      return const [];
    }
  }

  /// Whether the cached manifest explicitly declares a `config_schema` whose
  /// wire shape is not a list. [_schemaList] coerces that to an empty list so a
  /// malformed payload never throws, but it is still a broken descriptor rather
  /// than a capability that genuinely has no settings. Keep the established
  /// error report for the corrupted case; offer the inspect view only when the
  /// schema is honestly absent.
  static bool _hasMalformedConfigSchema(AppRecord app) {
    if (app.manifest == null || app.manifest!.isEmpty) return false;
    try {
      final manifest = jsonDecode(app.manifest!);
      if (manifest is! Map) return false;
      final raw = manifest['config_schema'];
      return raw != null && raw is! List;
    } catch (_) {
      return false;
    }
  }

  /// Backend config-schema fields can carry an `enum` of allowed values (e.g.
  /// an app's `op` or `mode`). Expose those choices as a dropdown instead of a
  /// free-text box so the UI cannot offer values the backend will reject.
  /// GET /apps/{app_id}/config-schema returns an app manifest's schema verbatim
  /// (the router does no validation), so a malformed custom-app manifest can
  /// carry a non-list `enum`. `as` throws a type error on a wrong type rather
  /// than yielding null, so check with `is` before reading the values.
  static List<String> _enumValues(dynamic field) {
    final raw = field is Map ? field['enum'] : null;
    if (raw is! List) return const <String>[];
    return raw.map((e) => e.toString()).toList();
  }

  /// Reads a text attribute of a config-schema field defensively. These fields
  /// come straight from GET /apps/{app_id}/config-schema, which proxies the app
  /// manifest without validating it — a custom app registered outside this UI
  /// can carry e.g. a numeric `name` or `type`. `as String?` throws a TypeError
  /// (it does not yield null) on a non-string, and these readers run in dialog
  /// build()/validator/save code, so one such value used to take down the whole
  /// Settings screen. Normalise through toString() like the other wire readers
  /// in this feature, falling back only when the value is absent.
  static String _schemaText(dynamic field, String key, [String fallback = '']) {
    if (field is! Map) return fallback;
    final value = field[key];
    return value == null ? fallback : value.toString();
  }

  /// Reads a config-schema field's `required` flag defensively. The same
  /// unvalidated manifest JSON that feeds [_schemaText]/[_enumValues] supplies
  /// this flag (GET /apps/{app_id}/config-schema proxies `config_schema`
  /// verbatim), so a custom-app manifest — or a cached/stale record — can carry
  /// "true"/"1" instead of a real JSON boolean. A bare `== true` then reads a
  /// required field as optional: its inline validator skips the "Required"
  /// check and an empty value is persisted, which the app only discovers at
  /// runtime. Parse through the shared wire-flag reader every other boolean in
  /// this feature uses, so stringified flags still enforce the schema.
  static bool _schemaRequired(dynamic field) =>
      field is Map && parseBoolFlag(field['required']);

  /// Config-schema fields whose value is a structured JSON document rather
  /// than a scalar. The backend stores config as a JSON object and many apps
  /// declare `list`/`object` fields (e.g. api_diff's exclude_dirs default is a
  /// list). These must round-trip as real lists/maps, not as strings.
  static bool _isJsonType(String ftype) =>
      const {'list', 'array', 'object', 'dict'}.contains(ftype);

  /// Serialise a config value into the text shown in the dialog. A structured
  /// default must use JSON syntax — Dart's `List.toString()` yields
  /// `[.git, __pycache__]`, which is not valid JSON and would be persisted as a
  /// broken string if the user saved without touching the field.
  static String _initialConfigText(String ftype, dynamic value) {
    if (value == null) return '';
    if (_isJsonType(ftype)) {
      return value is String ? value : jsonEncode(value);
    }
    return value.toString();
  }

  /// Inline validation mirroring the backend config-schema types so bad input
  /// is reported here instead of persisting a value of the wrong shape (which
  /// an app only discovers at runtime).
  static String? _validateConfigField(dynamic field, String text) {
    final ftype = _schemaText(field, 'type', 'string');
    final required = _schemaRequired(field);
    final value = text.trim();
    if (value.isEmpty) return required ? tr('Required') : null;
    switch (ftype) {
      case 'integer':
        return int.tryParse(value) == null ? tr('Enter a whole number') : null;
      case 'number':
      case 'float':
        return double.tryParse(value) == null ? tr('Enter a number') : null;
      case 'list':
      case 'array':
        try {
          if (jsonDecode(value) is List) return null;
        } catch (_) {}
        return tr('Enter a JSON list, e.g. ["a", "b"]');
      case 'object':
      case 'dict':
        try {
          if (jsonDecode(value) is Map) return null;
        } catch (_) {}
        return tr('Enter a JSON object, e.g. {"key": "value"}');
      default:
        return null;
    }
  }

  /// Convert the dialog text back to the value type the schema declares. This
  /// is the counterpart to [_initialConfigText] — without it numeric and
  /// structured fields would be stored as strings and break the app.
  static dynamic _parseConfigValue(String ftype, String text) {
    final value = text.trim();
    switch (ftype) {
      case 'boolean':
        return value == 'true';
      case 'integer':
        return int.tryParse(value) ?? 0;
      case 'number':
      case 'float':
        return double.tryParse(value) ?? 0.0;
      case 'list':
      case 'array':
        return value.isEmpty ? <dynamic>[] : jsonDecode(value);
      case 'object':
      case 'dict':
        return value.isEmpty ? <String, dynamic>{} : jsonDecode(value);
      default:
        return text;
    }
  }

  void _openConfigDialog(
    AgentRecord agent,
    AgentAppRecord installed,
    AppRecord app,
    List<dynamic> configSchema, {
    String? title,
    String? saveLabel,
    Future<void> Function(Map<String, dynamic> values)? onSave,
    SettingsApplyState applyState = SettingsApplyState.active,
  }) {
    if (configSchema.isEmpty) {
      // A manifest that declared a non-list schema is a malformed payload,
      // not a schema-less capability: keep its existing defensive error.
      if (_hasMalformedConfigSchema(app)) {
        _showError(tr('This app has no configurable settings'));
        return;
      }
      // Configure is offered on every installed capability, including those
      // with no declared fields. An error snackbar here was a dead action;
      // explain the truthful state instead and keep settings inspectable.
      showDialog<void>(
        context: context,
        builder: (_) => NoSettingsDialog(
          appName: app.name,
          agentName: agent.name,
          hasStoredConfig:
              installed.config != null && installed.config!.isNotEmpty,
        ),
      );
      return;
    }

    Map<String, dynamic> currentConfig = {};
    if (installed.config != null && installed.config!.isNotEmpty) {
      try {
        currentConfig = jsonDecode(installed.config!) as Map<String, dynamic>;
      } catch (_) {}
    }

    final controllers = <String, TextEditingController>{};
    // Backend config schemas support a `password` field type (e.g. notify's
    // api_key). Track reveal state per field so secrets stay masked by default
    // instead of being rendered in cleartext in this dialog.
    final obscured = <String, bool>{};
    for (final field in configSchema) {
      final fname = _schemaText(field, 'name');
      final ftype = _schemaText(field, 'type', 'string');
      final fdefault = field is Map ? field['default'] : null;
      final current = currentConfig[fname] ?? fdefault;
      var initial = _initialConfigText(ftype, current);
      final enumValues = _enumValues(field);
      // DropdownButtonFormField asserts when its value is not among its items.
      // A stored value outside the manifest's current enum (e.g. saved under an
      // older manifest) must be normalised or opening Configure crashes. Prefer
      // the schema default when it is still a valid choice.
      if (enumValues.isNotEmpty &&
          !_isJsonType(ftype) &&
          ftype != 'boolean' &&
          ftype != 'password' &&
          !enumValues.contains(initial)) {
        final fallback = fdefault?.toString() ?? '';
        initial = enumValues.contains(fallback) ? fallback : enumValues.first;
      }
      controllers[fname] = TextEditingController(text: initial);
      obscured[fname] = ftype == 'password';
    }

    // "Needs configuration" must also be readable where the user actually
    // fixes it. Reuse the same truthful, schema-driven observation the catalog
    // row and live-world card show: manifest fields declared required with no
    // stored value and no default. The note names only field keys (never a
    // stored value) and carries the backend-gap caveat in its tooltip. The form
    // stays editable and Save stays live — this backend neither validates nor
    // blocks enablement, so withholding an action here would fake semantics it
    // does not have. A pre-install dialog is already collecting those values,
    // so it does not need the note (see the `onSave == null` gate below).
    final readiness = inspectConfigReadiness(app, installed);
    final formKey = GlobalKey<FormState>();
    // A rejected write (bad value, network blip, app removed elsewhere) used
    // to pop this dialog before awaiting, disposing every controller and
    // losing the configuration the user just typed. Keep it mounted until the
    // write succeeds and report failures inline so the values stay editable
    // for a retry — the same pattern the Create/Save/Extend dialogs use.
    final saving = ValueNotifier<bool>(false);
    final failure = ValueNotifier<String?>(null);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title ?? tr('Configure {0} for {1}', [app.name, agent.name])),
        content: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: formKey,
            child: ListView(
              shrinkWrap: true,
              children: [
                // Keep the settings form real in every state, but say plainly
                // when what is being edited does not currently apply. The form
                // stays editable so settings remain inspectable while inactive.
                InactiveSettingsNotice(state: applyState),
                if (onSave == null && readiness.needsAttention)
                  ConfigReadinessNotice(readiness: readiness),
                ...configSchema.map<Widget>((field) {
                final fname = _schemaText(field, 'name');
                final ftype = _schemaText(field, 'type', 'string');
                final flabel = _schemaText(field, 'label', fname);
                final fdesc = _schemaText(field, 'description');
                final freq = _schemaRequired(field);
                final ctrl = controllers[fname]!;
                final enumValues = _enumValues(field);

                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ftype == 'boolean'
                      ? StatefulBuilder(builder: (ctx, setInnerState) {
                          final val = ctrl.text == 'true';
                          return CheckboxListTile(
                            title: Text('$flabel${freq ? ' *' : ''}',
                                style: const TextStyle(fontSize: 13)),
                            subtitle: fdesc.isNotEmpty
                                ? Text(fdesc, style: const TextStyle(fontSize: 11))
                                : null,
                            value: val,
                            onChanged: (v) => setInnerState(() => ctrl.text = v.toString()),
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                          );
                        })
                      : ftype == 'password'
                          ? StatefulBuilder(builder: (ctx, setInnerState) {
                              final hidden = obscured[fname] ?? true;
                              return TextFormField(
                                controller: ctrl,
                                obscureText: hidden,
                                validator: (v) => _validateConfigField(field, v ?? ''),
                                decoration: InputDecoration(
                                  labelText: '$flabel${freq ? ' *' : ''}',
                                  hintText: fdesc,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      hidden ? Icons.visibility : Icons.visibility_off,
                                      size: 18,
                                    ),
                                    tooltip: hidden ? tr('Show value') : tr('Hide value'),
                                    onPressed: () =>
                                        setInnerState(() => obscured[fname] = !hidden),
                                  ),
                                ),
                                keyboardType: TextInputType.visiblePassword,
                                style: const TextStyle(fontSize: 13),
                              );
                            })
                          : enumValues.isNotEmpty && !_isJsonType(ftype)
                              ? DropdownButtonFormField<String>(
                                  initialValue: ctrl.text,
                                  validator: (v) => _validateConfigField(field, v ?? ''),
                                  decoration: InputDecoration(
                                    labelText: '$flabel${freq ? ' *' : ''}',
                                    hintText: fdesc,
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  items: [
                                    for (final value in enumValues)
                                      DropdownMenuItem<String>(
                                        value: value,
                                        child: Text(
                                          value.isEmpty ? '(none)' : value,
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      ),
                                  ],
                                  onChanged: (value) => ctrl.text = value ?? '',
                                )
                              : TextFormField(
                                  controller: ctrl,
                                  validator: (v) => _validateConfigField(field, v ?? ''),
                                  decoration: InputDecoration(
                                    labelText: '$flabel${freq ? ' *' : ''}',
                                    hintText: fdesc,
                                    helperText: _isJsonType(ftype)
                                        ? ((ftype == 'list' || ftype == 'array')
                                            ? tr('JSON list, e.g. ["a", "b"]')
                                            : tr('JSON object, e.g. {"key": "value"}'))
                                        : null,
                                    helperMaxLines: 2,
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  keyboardType: ftype == 'integer'
                                      ? TextInputType.number
                                      : (ftype == 'number' || ftype == 'float')
                                          ? const TextInputType.numberWithOptions(decimal: true)
                                          : null,
                                  maxLines: _isJsonType(ftype) ? 3 : 1,
                                  style: const TextStyle(fontSize: 13),
                                ),
                );
                }),
                // Inline failure keeps the values the user entered editable
                // for a retry instead of losing them when the dialog closes.
                ValueListenableBuilder(
                  valueListenable: failure,
                  builder: (ctx, message, _) => message == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(tr('Failed to save: {0}', [message]),
                              style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(ctx).colorScheme.error)),
                        ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          ValueListenableBuilder(
            valueListenable: saving,
            builder: (ctx, busy, _) => TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: saving,
            builder: (ctx, busy, _) => FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      // Persist every field with the type its schema declares. The
                      // backend stores the whole config object on both PUT and install,
                      // so even untouched fields must be sent — and typed correctly.
                      final values = <String, dynamic>{};
                      for (final field in configSchema) {
                        final fname = _schemaText(field, 'name');
                        final ftype = _schemaText(field, 'type', 'string');
                        values[fname] = _parseConfigValue(ftype, controllers[fname]!.text);
                      }
                      saving.value = true;
                      failure.value = null;
                      String? failureMessage;
                      try {
                        // The default path edits an existing installation. An
                        // install hands an `onSave` callback that persists the
                        // values atomically with POST /agents/{id}/apps instead.
                        if (onSave != null) {
                          await onSave(values);
                        } else {
                          await widget.appService.setAppConfig(agent.agentId, app.appId, values);
                          _showSuccess(tr('Configuration saved'));
                          _backgroundRefresh();
                        }
                      } catch (e) {
                        failureMessage = e.toString();
                      }
                      if (!ctx.mounted) return;
                      if (failureMessage == null) {
                        Navigator.pop(ctx);
                      } else {
                        saving.value = false;
                        failure.value = failureMessage;
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(saveLabel ?? tr('Save')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _apps.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // A bare trio of green bars with no text or spinner reads as an
            // empty/broken page on a slow backend (VUX31-10). Name the state
            // so the shimmer reads as loading.
            Text(tr('Loading apps…'), style: TextStyle(fontSize: 13, color: Colors.grey)),
            SizedBox(height: 12),
            ShimmerWidget(height: 14, borderRadius: 4),
            SizedBox(height: 16),
            ShimmerWidget(height: 120, borderRadius: 12),
            SizedBox(height: 8),
            ShimmerWidget(height: 120, borderRadius: 12),
            SizedBox(height: 8),
            ShimmerWidget(height: 120, borderRadius: 12),
          ],
        ),
      );
    }

    if (_apps.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.apps, size: 48, color: Colors.grey),
            const SizedBox(height: 12),
            Text(tr('No apps registered')),
            const SizedBox(height: 4),
            Text(tr('Built-in apps are auto-discovered; use + to register a custom app'), style: TextStyle(fontSize: 13, color: Colors.grey)),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _fullLoad,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(tr('Refresh')),
            ),
          ],
        ),
      );
    }

    // Installations whose registry row has gone (e.g. an unregistered app)
    // have no catalog card to render them. Derive the truthful "source missing"
    // state so they are never silently omitted from the world.
    final missingSources = findMissingSourceInstallations(_apps, _agentApps);
    final rows = groupedApps(_apps, _groups, _openGroups);

    return Stack(
      children: [
        ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
          itemCount: rows.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Apps is an agent-data tab like Notes/Diary/Alarms, so it
                  // offers the same cross-tab jump bar for the handed-over
                  // agent (the id both cards below default to). Without it the
                  // only way from Apps to an agent's other data was back
                  // through Agents.
                  //
                  // Unlike Notes/Diary/Alarms, Apps has content even with no
                  // agents (the registry is global), so `build` does not early-
                  // return on an empty agent list. Guard the nav here: the two
                  // cards below already render nothing without agents, and a
                  // null selection must not be passed to the nav bar.
                  if (widget.onOpenAgentSection != null && _selectedAgentId != null)
                    AgentSectionNav(
                      agentId: _selectedAgentId!,
                      current: 'apps',
                      onOpen: widget.onOpenAgentSection!,
                    ),
                  // The global registry below stays useful with no agents, so
                  // this tab cannot early-return like Notes/Diary/Alarms do.
                  // Surface the same "Go to Agents" escape hatch here so the
                  // per-app "No agents to install on" hint is no longer a dead
                  // end: the only place an agent can be created is Agents.
                  if (widget.agents.isEmpty && widget.onOpenAgents != null)
                    Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Icon(Icons.person_off,
                                size: 20,
                                color: Theme.of(context).colorScheme.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr('No agents to install apps on'),
                                style: TextStyle(fontSize: 13),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: widget.onOpenAgents,
                              icon: const Icon(Icons.person_add, size: 16),
                              label: Text(tr('Go to Agents'),
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  _OpenTabsSection(
                    apiClient: widget.apiClient,
                    appService: widget.appService,
                    agents: widget.agents,
                    initialAgentId: _selectedAgentId,
                    focusToken: widget.focusToken,
                    onAgentChanged: _onAgentChanged,
                  ),
                  for (final agent in widget.agents)
                    if (agent.agentId == _selectedAgentId)
                      AppSetsCard(
                        service: widget.appService,
                        agent: agent,
                        apps: _apps,
                        installed: _agentApps[agent.agentId]
                            ?.map((a) => a.appId)
                            .toSet(),
                        onAdded: _onSetAdded,
                      ),
                  _EnabledAppsSection(
                    key: ValueKey(_installsChanged),
                    appService: widget.appService,
                    agents: widget.agents,
                    allApps: _apps,
                    initialAgentId: _selectedAgentId,
                    focusToken: widget.focusToken,
                    onAgentChanged: _onAgentChanged,
                  ),
                  _MissingSourcesCard(
                    entries: missingSources,
                    agents: widget.agents,
                    onUninstall: _uninstallApp,
                  ),
                  // The capability API's `updating` state cannot be derived from
                  // this backend: registry metadata is overwritten on manifest
                  // change with no migration, revision or revalidation. Make that
                  // gap readable once for the whole browser instead of faking a
                  // state or offering a reconcile control that cannot succeed.
                  UpdateGapNotice(
                    gap: inspectUpdateGap(
                      _agentApps.values.expand((rows) => rows),
                    ),
                  ),
                ],
              );
            }
            final row = rows[index - 1];
            if (row.group case final AppGroup group) {
              return AppGroupTile(
                group: group,
                open: _openGroups.contains(group.id),
                installed: _agentApps[_selectedAgentId]?.map((a) => a.appId).toSet(),
                onTap: () => setState(() {
                  if (!_openGroups.remove(group.id)) _openGroups.add(group.id);
                }),
              );
            }
            final app = row.app!;
            // One truthful state for the tab-wide selected agent, resolved by
            // the same schema-driven function the expanded rows use. Showing it
            // on the collapsed row makes the catalog scannable without opening
            // every capability. No chip is shown before that agent's
            // installations have loaded (or when there is no agent), rather
            // than guessing "Available" from an unread list.
            final selectedAgentApps = _selectedAgentId == null
                ? null
                : _agentApps[_selectedAgentId];
            final selectedInstallations = selectedAgentApps
                ?.where((a) => a.appId == app.appId)
                .toList();
            final selectedInstalled = (selectedInstallations != null &&
                    selectedInstallations.isNotEmpty)
                ? selectedInstallations.first
                : null;
            final selectedLife = selectedAgentApps == null
                ? null
                : resolveCapabilityLifecycle(app, selectedInstalled);
            // The same read-only needs-configuration observation the expanded
            // row and Enabled Apps card show. This backend auto-enables without
            // validating settings, so the green "Enabled" chip above can hide a
            // missing required field; carry a compact marker on the scannable
            // collapsed row too, with no disabled or invented action.
            final selectedReadiness = selectedInstalled == null
                ? null
                : inspectConfigReadiness(app, selectedInstalled);
            return Card(
              key: ValueKey(app.appId),
              margin: EdgeInsets.only(left: row.inGroup ? 16 : 0, bottom: 8),
              child: ExpansionTile(
                leading: Text(app.icon, style: const TextStyle(fontSize: 20)),
                title: Text(app.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Row(
                  children: [
                    Flexible(
                      child: Text('${app.appId} v${app.version}',
                          style: const TextStyle(fontSize: 12),
                          overflow: TextOverflow.ellipsis),
                    ),
                    if (selectedLife case final CapabilityLifecycle life) ...[
                      const SizedBox(width: 8),
                      CapabilityStateChip(lifecycle: life),
                    ],
                    if (selectedReadiness?.needsAttention ?? false) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: ConfigReadinessChip(readiness: selectedReadiness!),
                      ),
                    ],
                  ],
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Cap the prose measure: uncapped, the description ran
                        // the full ~1070 px card as one line on desktop
                        // (VUX31-13). At 390 px the cap is a no-op.
                        if (app.description.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 680),
                              child: Text(app.description, style: const TextStyle(fontSize: 13, height: 1.4)),
                            ),
                          ),
                        Text(tr('Author: {0}', [app.author]), style: const TextStyle(fontSize: 12)),
                        // Colors.green/red on the card fill only reach ~2.5–3.3:1
                        // (VUX31-03); the darker pair stays above 4.5:1 while
                        // keeping the available/unavailable meaning.
                        Text(tr('Available: {0}', [app.isAvailable ? tr('Yes') : tr('No')]),
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: app.isAvailable
                                    ? const Color(0xFF1B5E20)
                                    : const Color(0xFFB71C1C))),
                        Row(
                          children: [
                            Text(tr('Type: {0}', [app.type]), style: const TextStyle(fontSize: 12)),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () => _showAppDetails(app),
                              icon: const Icon(Icons.info_outline, size: 16),
                              label: Text(tr('Details'), style: TextStyle(fontSize: 12)),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit, size: 16),
                              tooltip: tr('Edit app'),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _openAppForm(app),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 16),
                              tooltip: tr('Unregister app'),
                              color: Colors.red,
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _unregisterApp(app),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (widget.agents.isEmpty)
                          Text(tr('No agents to install on'), style: TextStyle(fontSize: 13, color: Colors.grey))
                        else
                          ...widget.agents.map((agent) {
                            final installedList = _agentApps[agent.agentId]
                                ?.where((a) => a.appId == app.appId)
                                .toList();
                            final installed = (installedList != null && installedList.isNotEmpty)
                                ? installedList.first
                                : null;
                            final isEnabled = installed?.isEnabled ?? false;
                            // One truthful lifecycle per (app, agent) drives both
                            // what the user sees and which actions are offered,
                            // so no app-specific branch can creep into this view.
                            final lifecycle =
                                resolveCapabilityLifecycle(app, installed);
                            // A truthful, read-only readiness observation — not
                            // a backend-validated state. The manifest declares
                            // required fields; the stored config has no value
                            // for them. Say so without disabling Configure or
                            // claiming the backend validated anything (it does
                            // not — see ConfigReadiness.missingConfigNotice).
                            final readiness = installed == null
                                ? null
                                : inspectConfigReadiness(app, installed);
                            final toggleKey = '${agent.agentId}:${app.appId}';
                            final isToggling = _togglingApps.contains(toggleKey);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                children: [
                                  Icon(
                                    installed != null ? Icons.check_circle : Icons.radio_button_unchecked,
                                    size: 16,
                                    // Same AA pair as the Available line above
                                    // (VUX31-03); the unchecked state keeps the
                                    // neutral grey.
                                    color: installed != null
                                        ? const Color(0xFF1B5E20)
                                        : Colors.grey,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text('${agent.name} (${agent.agentId})',
                                            style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: installed != null ? FontWeight.w600 : null)),
                                        // GET /agents/{id}/apps returns installed_at
                                        // and updated_at on every installation record,
                                        // and enable/disable/config bump updated_at.
                                        // The model parses both but no view rendered
                                        // them; surface the last remaining timestamp
                                        // here. A null value (the optimistic placeholder
                                        // created at install time) renders as a dash.
                                        if (installed != null)
                                          Text(
                                            tr('Installed {0}  ·  Updated {1}', [_formatTimestamp(installed.installedAt), _formatTimestamp(installed.updatedAt)]),
                                            style: const TextStyle(
                                                fontSize: 10, color: Colors.grey),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        CapabilityStateBadge(lifecycle: lifecycle),
                                        if (readiness?.needsAttention ?? false)
                                          ConfigReadinessNotice(
                                              readiness: readiness!),
                                      ],
                                    ),
                                  ),
                                  if (installed != null) ...[
                                    // The backend's /enable route ignores
                                    // availability; offering enable here would
                                    // put a dead capability into the live world.
                                    // The tooltip explains the disabled switch.
                                    Tooltip(
                                      message: lifecycle.canToggle
                                          ? tr('Enable or disable {0} for {1}', [app.name, agent.name])
                                          : lifecycle.reason,
                                      child: SizedBox(
                                        height: 32,
                                        child: isToggling
                                            ? const SizedBox(
                                                width: 20, height: 20,
                                                child: CircularProgressIndicator(strokeWidth: 2))
                                            : Switch(
                                                value: isEnabled,
                                                onChanged: lifecycle.canToggle
                                                    ? (_) => _toggleApp(agent.agentId, app.appId, isEnabled)
                                                    : null,
                                                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                              ),
                                      ),
                                    ),
                                    if (lifecycle.canConfigure)
                                      IconButton(
                                        icon: const Icon(Icons.settings, size: 18),
                                        onPressed: () {
                                          _configureApp(agent, installed, app);
                                        },
                                        visualDensity: VisualDensity.compact,
                                        tooltip: tr('Configure'),
                                      ),
                                    if (lifecycle.canUninstall)
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline, size: 18),
                                        onPressed: () => _uninstallApp(agent.agentId, app.appId),
                                        visualDensity: VisualDensity.compact,
                                        color: Colors.red,
                                      ),
                                  ] else ...[
                                    // POST /agents/{id}/apps rejects an app whose
                                    // registry record has is_available=false with
                                    // 400 "App is not available". The list is loaded
                                    // with /apps/all, so unavailable apps are shown
                                    // here; offering an install button for them was
                                    // an action that could never succeed. Gate the
                                    // button on is_available and point the user to
                                    // the Edit form's Available switch (the existing
                                    // PUT /apps/{id} control for that flag).
                                    Tooltip(
                                      message: lifecycle.canInstall
                                          ? tr('Install for {0}', [agent.name])
                                          : lifecycle.reason,
                                      child: IconButton(
                                        icon: Icon(
                                          Icons.download,
                                          size: 18,
                                          color: lifecycle.canInstall ? null : Colors.grey,
                                        ),
                                        onPressed: lifecycle.canInstall
                                            ? () => _prepareInstall(agent, app)
                                            : null,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              FloatingActionButton(
                heroTag: 'add_app',
                mini: true,
                tooltip: tr('Register app'),
                onPressed: () => _openAppForm(null),
                child: const Icon(Icons.add),
              ),
              const SizedBox(height: 12),
              FloatingActionButton(
                heroTag: 'refresh_apps',
                mini: true,
                tooltip: tr('Refresh apps'),
                onPressed: _fullLoad,
                child: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// POST /agents/{id}/apps accepts an optional `config` that is stored on the
  /// installation atomically. Apps with a config schema used to be installed
  /// empty and only configurable via a second PUT — leaving a window where an
  /// agent could run an unconfigured app. When a schema exists, collect the
  /// values first and hand them to [onSave] so install and configure are one
  /// step; apps without a schema install directly as before.
  Future<void> _prepareInstall(AgentRecord agent, AppRecord app) async {
    List<dynamic> configSchema = _manifestConfigSchema(app);
    try {
      final data =
          await widget.apiClient.get('/apps/${app.appId}/config-schema');
      // Read the router's unvalidated `config_schema` defensively (see
      // [_schemaList]) so a malformed value does not throw and get swallowed by
      // the catch below, which would fall back to the stale cached manifest on
      // this install-with-config path too.
      final fetched = _schemaList(data['config_schema']);
      if (fetched.isNotEmpty) configSchema = fetched;
    } catch (_) {
      // Keep the manifest-derived schema as fallback.
    }
    if (!mounted) return;
    if (configSchema.isEmpty) {
      try {
        await _installApp(agent.agentId, app.appId);
      } catch (e) {
        _showError(e.toString());
      }
      return;
    }
    // A placeholder installation with no saved config makes the dialog seed
    // each field from its schema default instead of an edit-time value.
    final placeholder = AgentAppRecord(agentId: agent.agentId, appId: app.appId);
    _openConfigDialog(
      agent,
      placeholder,
      app,
      configSchema,
      title: tr('Configure & install {0} for {1}', [app.name, agent.name]),
      saveLabel: tr('Install'),
      onSave: (values) => _installApp(agent.agentId, app.appId, config: values),
    );
  }

  /// Installs an app, optionally with the configuration collected in the
  /// Configure dialog. Failures are rethrown so the caller decides how to
  /// report them: the dialog keeps itself open with an inline error (values
  /// stay editable), while a schema-less direct install shows a snackbar.
  Future<void> _installApp(
    String agentId,
    String appId, {
    Map<String, dynamic>? config,
  }) async {
    final installed = await widget.appService.installApp(
      agentId,
      appId,
      config: config != null ? jsonEncode(config) : null,
    );
    // Report the backend's auto-enable-on-install truth instead of implying a
    // clean "installed, disabled" result the response did not return. Both the
    // schema-less and the configure-with-install paths land here, so the gap is
    // explained once, from the real is_enabled flag, with no invented state.
    _showInstallSuccess(InstallOutcome.fromRecord(installed));
    if (mounted) setState(() => _installsChanged++);
    _backgroundRefresh();
  }

  Future<void> _uninstallApp(String agentId, String appId) async {
    final agentApps = _agentApps[agentId];
    if (agentApps == null) return;
    final idx = agentApps.indexWhere((a) => a.appId == appId);
    if (idx < 0) return;

    // Uninstall is the one irreversible lifecycle action, so explain its impact
    // before doing it. Read the agent's open tabs through the existing typed
    // endpoint (GET /agents/{id}/tabs) so the warning reflects current backend
    // state; a failed read degrades to "unknown", never to a false zero.
    Iterable<TabRecord>? tabs;
    try {
      tabs = await widget.appService.getAgentTabs(agentId);
    } catch (_) {
      tabs = null;
    }
    if (!mounted) return;
    final impact = describeUninstallImpact(appId, agentApps[idx], tabs: tabs);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Uninstall app')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(impact.summary, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 8),
            Text(
              UninstallImpact.retentionNotice,
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Uninstall')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final removed = agentApps.removeAt(idx);
    setState(() {});
    try {
      await widget.appService.uninstallApp(agentId, appId);
      _showSuccess(tr('App uninstalled'));
      if (mounted) setState(() => _installsChanged++);
      _backgroundRefresh();
    } catch (e) {
      agentApps.insert(idx, removed);
      if (mounted) setState(() {});
      _showError(e.toString());
    }
  }

  Future<void> _toggleApp(String agentId, String appId, bool enabled) async {
    final key = '$agentId:$appId';
    if (_togglingApps.contains(key)) return;
    _togglingApps.add(key);

    _updateLocalAppState(agentId, appId, !enabled);
    if (mounted) setState(() {});

    try {
      if (enabled) {
        await widget.appService.disableApp(agentId, appId);
      } else {
        await widget.appService.enableApp(agentId, appId);
      }
      _backgroundRefresh();
    } catch (e) {
      _updateLocalAppState(agentId, appId, enabled);
      if (mounted) setState(() {});
      if (mounted) _showError(e.toString());
    } finally {
      _togglingApps.remove(key);
    }
  }

  /// Reads the authoritative app record from the backend's single-entity
  /// capability (GET /apps/{app_id}) before the edit form is seeded from it.
  /// The registry list is loaded once per session and cached, so an app changed
  /// in another session left the cached row stale — the edit form showed the old
  /// values (including an old manifest's parameters/outputs) and saving PUT them
  /// straight back, silently clobbering the newer record. Refresh first, use the
  /// fresh record for the form, and fold it into the in-memory list so both
  /// agree. Best-effort: a failed lookup keeps the cached row as a usable
  /// fallback (the form still works offline / during a backend blip). The app id
  /// is read-only on edit, so `cached.appId` is a stable key.
  Future<AppRecord> _freshAppForEdit(AppRecord cached) async {
    try {
      final fresh = await widget.appService.getApp(cached.appId);
      if (mounted) {
        final idx = _apps.indexWhere((a) => a.appId == cached.appId);
        if (idx >= 0) setState(() => _apps[idx] = fresh);
      }
      return fresh;
    } catch (_) {
      return cached;
    }
  }

  Future<void> _openAppForm(AppRecord? existing) async {
    // Seed the edit form from the backend's live record, not the cached list
    // row (see [_freshAppForEdit]). Adds are unaffected.
    final seed = existing == null ? null : await _freshAppForEdit(existing);
    if (existing != null && !mounted) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => AppFormScreen(
          existing: seed,
          appService: widget.appService,
        ),
      ),
    );
    if (changed != true) return;
    await _fullLoad();
    widget.onRefresh();
  }

  Future<void> _unregisterApp(AppRecord app) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Unregister App')),
        content: Text(
          tr('Remove "{0}" ({1}) from the registry? Installations on agents will remain but may stop working.', [app.name, app.appId]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Unregister')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final idx = _apps.indexWhere((a) => a.appId == app.appId);
    if (idx < 0) return;
    _apps.removeAt(idx);
    if (mounted) setState(() {});
    try {
      await widget.appService.unregisterApp(app.appId);
      _showSuccess(tr('App unregistered'));
      await _fullLoad();
      widget.onRefresh();
    } catch (e) {
      _apps.insert(idx, app);
      if (mounted) setState(() {});
      _showError(e.toString());
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Theme.of(context).colorScheme.error),
    );
  }

  void _showSuccess(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.green.shade600),
    );
  }

  /// A successful install reads as "installed, disabled" in the capability API,
  /// but this backend reports the new installation as already enabled. Keep the
  /// short success line and add the backend-gap explanation only when the
  /// response actually carries that flag, so the browser never claims an
  /// auto-enable the backend did not do.
  void _showInstallSuccess(InstallOutcome outcome) {
    if (!mounted) return;
    final notice = outcome.notice;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('App installed')),
            if (notice != null) ...[
              const SizedBox(height: 4),
              Text(notice, style: const TextStyle(fontSize: 11)),
            ],
          ],
        ),
        backgroundColor: Colors.green.shade600,
      ),
    );
  }
}

/// Read-only browser for installations whose capability source has vanished.
///
/// These rows have no catalog card, so without this view they were a silent
/// omission from the agent's world. Every line is derivable from the registry
/// list and the per-agent installation list the tab already loads. No enable
/// switch or Configure action is rendered: with no source they could never
/// work, so withholding them is honest rather than a dead control. Uninstall
/// is the one action that still works and is offered with its real impact.
class _MissingSourcesCard extends StatelessWidget {
  const _MissingSourcesCard({
    required this.entries,
    required this.agents,
    required this.onUninstall,
  });

  final List<MissingSourceInstallation> entries;
  final List<AgentRecord> agents;
  final void Function(String agentId, String appId) onUninstall;

  String _agentLabel(String agentId) {
    for (final agent in agents) {
      if (agent.agentId == agentId) return '${agent.name} ($agentId)';
    }
    return agentId;
  }

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.extension_off,
                    size: 18, color: Theme.of(context).colorScheme.error),
                const SizedBox(width: 8),
                Text(tr('Unavailable installations'),
                    style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 8),
            ...entries.map((entry) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.extension_off, size: 18),
                  // With no registry record there is no display name; the
                  // installation's app id is the honest identifier.
                  title: Text(entry.installation.appId,
                      style: const TextStyle(fontSize: 13)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('{0}  ·  Updated {1}', [_agentLabel(entry.agentId), _AppsTabState._formatTimestamp(entry.installation.updatedAt)]),
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      CapabilityStateBadge(lifecycle: entry.lifecycle),
                      if (entry.hasStoredConfig)
                        Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Text(
                            MissingSourceInstallation.configNotice,
                            style: TextStyle(fontSize: 10, color: Colors.grey),
                          ),
                        ),
                    ],
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline,
                        size: 18, color: Colors.red),
                    tooltip: tr('Uninstall'),
                    onPressed: () => onUninstall(
                        entry.agentId, entry.installation.appId),
                  ),
                )),
          ],
        ),
      ),
    );
  }
}

/// Exposes the backend's open-tab router capability:
///   GET  /agents/{agent_id}/tabs        — list an agent's open app tabs
///   PATCH /tabs/{tab_id}/persist        — toggle a tab's persistence
///
/// Both reads and writes go through the API client: the list via
/// `ApiClient.getList`, the toggle via [AppService.toggleTabPersistence] (which
/// uses `ApiClient.patch`). No URI, token, encryption or error handling is
/// duplicated here (issue #359 — never bypass the API client). The switch
/// updates optimistically and rolls back on failure.
class _OpenTabsSection extends StatefulWidget {
  final ApiClient apiClient;
  final AppService appService;
  final List<AgentRecord> agents;
  final String? initialAgentId;
  final int focusToken;
  /// Reports a dropdown change to the parent so the nav bar and the sibling
  /// card follow the same agent.
  final void Function(String agentId)? onAgentChanged;

  const _OpenTabsSection({
    required this.apiClient,
    required this.appService,
    required this.agents,
    this.initialAgentId,
    this.focusToken = 0,
    this.onAgentChanged,
  });

  @override
  State<_OpenTabsSection> createState() => _OpenTabsSectionState();
}

class _OpenTabsSectionState extends State<_OpenTabsSection> {
  String? _agentId;
  List<Map<String, dynamic>> _tabs = [];
  bool _loading = false;
  final Set<String> _toggling = {};
  CancelToken? _cancelToken;

  /// GET /agents/{id}/tabs returns model-supplied `tab_label` and `tab_id`
  /// values. `as String?` throws a TypeError on a non-string (it does not yield
  /// null), so one malformed row took down the whole Apps tab while rendering
  /// the Open Tabs section. Read every wire field through toString() like the
  /// Notes, Alarms and Runtime readers already do.
  static String _tabText(Map<String, dynamic> tab, String key) =>
      tab[key]?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.agents.isNotEmpty) {
      _agentId = widget.initialAgentId ?? widget.agents.first.agentId;
      _loadTabs();
    }
  }

  @override
  void didUpdateWidget(_OpenTabsSection old) {
    super.didUpdateWidget(old);
    final requested = widget.initialAgentId;
    final handoff = requested != null &&
        widget.focusToken != old.focusToken &&
        _agentId != requested;
    // The parent owns the tab-wide selection shared with the nav bar and the
    // sibling card. A change made in *that* card's dropdown (or a re-point
    // after a deletion) arrives here as a new initialAgentId; follow it so all
    // three views show the same agent. Our own dropdown change is a no-op here
    // because _agentId already equals the new requested id.
    final externalChange = requested != null &&
        requested != old.initialAgentId &&
        _agentId != requested;
    // This card has its own agent dropdown. If that agent is deleted elsewhere
    // without a hand-off, DropdownButtonFormField throws when its value is no
    // longer among its items — re-point to a surviving agent before build runs.
    final stale = _agentId != null &&
        !widget.agents.any((a) => a.agentId == _agentId);
    final missing = _agentId == null && widget.agents.isNotEmpty;
    if (!handoff && !externalChange && !stale && !missing) return;
    final next = widget.agents.isEmpty
        ? null
        : ((handoff || externalChange) &&
                widget.agents.any((a) => a.agentId == requested))
            ? requested
            : widget.agents.first.agentId;
    setState(() => _agentId = next);
    if (next != null) _loadTabs();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _loadTabs() async {
    final agentId = _agentId;
    if (agentId == null) return;
    _cancelToken?.cancel();
    _cancelToken = CancelToken();
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final data = await widget.apiClient.getList(
        '/agents/$agentId/tabs',
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      setState(() {
        _tabs = data
            .whereType<Map<String, dynamic>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || _cancelToken?.isCancelled == true) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _setPersistence(Map<String, dynamic> tab, bool persistent) async {
    final tabId = _tabText(tab, 'tab_id');
    if (tabId.isEmpty || _toggling.contains(tabId)) return;
    _toggling.add(tabId);
    final old = tab['is_persistent'];
    tab['is_persistent'] = persistent;
    if (mounted) setState(() {});
    try {
      final confirmed = await _patchTabPersistence(tabId, persistent);
      if (confirmed != null && mounted) {
        final idx = _tabs.indexWhere((t) => _tabText(t, 'tab_id') == tabId);
        if (idx >= 0) _tabs[idx]['is_persistent'] = confirmed;
      }
      _showSnack(
        persistent
            ? tr('Tab will persist across restarts')
            : tr('Tab persistence disabled'),
        success: true,
      );
    } catch (e) {
      tab['is_persistent'] = old;
      if (mounted) setState(() {});
      _showSnack(tr('Failed to update tab: {0}', [e]), success: false);
    } finally {
      _toggling.remove(tabId);
    }
  }

  /// Route the PATCH through [AppService]/[ApiClient] like every other backend
  /// call (issue #359). This used to hand-roll the URI, Bearer header, payload
  /// encryption and response decryption with `http.patch`, duplicating the
  /// transport's auth/401/integrity handling and silently drifting from it.
  ///
  /// The service model keeps "field absent" as a null confirmation so the
  /// caller retains its optimistic switch value, matching the old contract.
  Future<bool?> _patchTabPersistence(String tabId, bool persistent) async {
    final result = await widget.appService.toggleTabPersistence(
      tabId,
      persistent: persistent,
    );
    return result.isPersistent;
  }

  void _showSnack(String message, {required bool success}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success
            ? Colors.green.shade600
            : Theme.of(context).colorScheme.error,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.agents.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tab,
                    size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(tr('Open Tabs'), style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _agentId,
              isDense: true,
              decoration: InputDecoration(
                labelText: tr('Agent'),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: widget.agents
                  .map((a) => DropdownMenuItem<String>(
                        value: a.agentId,
                        child: Text('${a.name} (${a.agentId})'),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v == null || v == _agentId) return;
                setState(() {
                  _agentId = v;
                  _tabs = [];
                });
                widget.onAgentChanged?.call(v);
                _loadTabs();
              },
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              )
            else if (_tabs.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('No open tabs for this agent'),
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              )
            else
              ..._tabs.map((tab) {
                final tabId = _tabText(tab, 'tab_id');
                final appId = _tabText(tab, 'app_id');
                // tab_label is optional on the backend. Fall back to the app
                // id (then the tab id) when it is absent or blank so a row
                // never renders with an empty title.
                final rawLabel = _tabText(tab, 'tab_label');
                final label = rawLabel.isNotEmpty
                    ? rawLabel
                    : (appId.isNotEmpty ? appId : tabId);
                final persistent = parseBoolFlag(tab['is_persistent']);
                final busy = _toggling.contains(tabId);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.tab, size: 18),
                  title: Text(label, style: const TextStyle(fontSize: 13)),
                  subtitle: Text('$appId  |  $tabId',
                      style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  trailing: busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Switch(
                          value: persistent,
                          onChanged: (v) => _setPersistence(tab, v),
                        ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

/// Exposes the backend's enabled-apps router capability:
///   GET /agents/{agent_id}/apps/enabled
///
/// The per-app cards below show an enable switch on every installation, but
/// there was no single view answering "which apps are currently enabled for
/// this agent?" that comes straight from the backend's filtered endpoint.
/// Mirrors the agent hand-off / loading behaviour of [_OpenTabsSection].
class _EnabledAppsSection extends StatefulWidget {
  final AppService appService;
  final List<AgentRecord> agents;
  /// Registry records, used only to resolve an app id to a display name.
  final List<AppRecord> allApps;
  final String? initialAgentId;
  final int focusToken;
  /// Reports a dropdown change to the parent so the nav bar and the sibling
  /// card follow the same agent.
  final void Function(String agentId)? onAgentChanged;

  const _EnabledAppsSection({
    super.key,
    required this.appService,
    required this.agents,
    required this.allApps,
    this.initialAgentId,
    this.focusToken = 0,
    this.onAgentChanged,
  });

  @override
  State<_EnabledAppsSection> createState() => _EnabledAppsSectionState();
}

class _EnabledAppsSectionState extends State<_EnabledAppsSection> {
  String? _agentId;
  List<AgentAppRecord> _enabledApps = [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.agents.isNotEmpty) {
      _agentId = widget.initialAgentId ?? widget.agents.first.agentId;
      _load();
    }
  }

  @override
  void didUpdateWidget(_EnabledAppsSection old) {
    super.didUpdateWidget(old);
    final requested = widget.initialAgentId;
    final handoff = requested != null &&
        widget.focusToken != old.focusToken &&
        _agentId != requested;
    // The parent owns the tab-wide selection shared with the nav bar and the
    // sibling card. A change made in *that* card's dropdown (or a re-point
    // after a deletion) arrives here as a new initialAgentId; follow it so all
    // three views show the same agent. Our own dropdown change is a no-op here
    // because _agentId already equals the new requested id.
    final externalChange = requested != null &&
        requested != old.initialAgentId &&
        _agentId != requested;
    // This card has its own agent dropdown. If that agent is deleted elsewhere
    // without a hand-off, DropdownButtonFormField throws when its value is no
    // longer among its items — re-point to a surviving agent before build runs.
    final stale = _agentId != null &&
        !widget.agents.any((a) => a.agentId == _agentId);
    final missing = _agentId == null && widget.agents.isNotEmpty;
    if (!handoff && !externalChange && !stale && !missing) return;
    final next = widget.agents.isEmpty
        ? null
        : ((handoff || externalChange) &&
                widget.agents.any((a) => a.agentId == requested))
            ? requested
            : widget.agents.first.agentId;
    setState(() => _agentId = next);
    if (next != null) _load();
  }

  Future<void> _load() async {
    final agentId = _agentId;
    if (agentId == null || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final apps =
          await widget.appService.getAgentApps(agentId, enabledOnly: true);
      if (!mounted) return;
      setState(() {
        _enabledApps = apps;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _enabledApps = [];
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _appName(String appId) {
    for (final app in widget.allApps) {
      if (app.appId == appId) return app.name;
    }
    return appId;
  }

  /// Resolve the same truthful lifecycle the catalog rows use. The backend's
  /// `GET /agents/{id}/apps/enabled` filters only on `is_enabled` — it does not
  /// check catalog availability or even that the source still exists — so this
  /// card can list an enabled installation that is unavailable (registry flag
  /// off) or whose app was unregistered. Rendering such a row as a healthy
  /// "Enabled App" hid real capability state. Reusing the resolver keeps this
  /// schema-driven: no app id or per-app rule is involved.
  CapabilityLifecycle _lifecycleFor(AgentAppRecord installed) {
    for (final app in widget.allApps) {
      if (app.appId == installed.appId) {
        return resolveCapabilityLifecycle(app, installed);
      }
    }
    return CapabilityLifecycle.sourceMissing(installed);
  }

  /// The needs-configuration condition must be readable in the live-world card
  /// too, not just in the catalog row. This backend auto-enables on install and
  /// has no config validation, so an enabled row can be missing required
  /// settings. Reusing the same pure, schema-driven observation the catalog uses
  /// keeps the two views consistent and adds no app-specific rule. A source that
  /// was unregistered has no manifest to read, so it yields an unreadable (and
  /// therefore silent) observation rather than a guessed "configured" state.
  ConfigReadiness _readinessFor(AgentAppRecord installed) {
    for (final app in widget.allApps) {
      if (app.appId == installed.appId) {
        return inspectConfigReadiness(app, installed);
      }
    }
    return const ConfigReadiness(
      missingFields: <String>[],
      declaredRequiredFields: 0,
      schemaReadable: false,
    );
  }

  /// Only anomalous rows need a badge here. The card is already titled "Enabled
  /// Apps", so a second green "Enabled" label would be noise; an unavailable
  /// (or source-missing) row, on the other hand, must not masquerade as healthy.
  Widget? _stateBadgeFor(AgentAppRecord installed) {
    final life = _lifecycleFor(installed);
    return life.state == CapabilityLifecycleState.unavailable
        ? CapabilityStateBadge(lifecycle: life)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.agents.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.play_circle_outline,
                    size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(tr('Enabled Apps'),
                    style: Theme.of(context).textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _agentId,
              isDense: true,
              decoration: InputDecoration(
                labelText: tr('Agent'),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: widget.agents
                  .map((a) => DropdownMenuItem<String>(
                        value: a.agentId,
                        child: Text('${a.name} (${a.agentId})'),
                      ))
                  .toList(),
              onChanged: (v) {
                if (v == null || v == _agentId) return;
                setState(() {
                  _agentId = v;
                  _enabledApps = [];
                });
                widget.onAgentChanged?.call(v);
                _load();
              },
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('Failed to load: {0}', [_error]),
                    style: TextStyle(
                        fontSize: 12, color: Theme.of(context).colorScheme.error)),
              )
            else if (_enabledApps.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('No enabled apps for this agent'),
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              )
            else
              ..._enabledApps.map((installed) {
                final readiness = _readinessFor(installed);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.extension, size: 18),
                  title: Text(_appName(installed.appId),
                      style: const TextStyle(fontSize: 13)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          tr('{0}  ·  Updated {1}', [installed.appId, _AppsTabState._formatTimestamp(installed.updatedAt)]),
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                      // An enabled row is not necessarily a healthy one: the
                      // backend's enabled list ignores availability and source
                      // existence. Flag the anomaly with its real reason here
                      // instead of letting it masquerade as a healthy app.
                      if (_stateBadgeFor(installed) case final Widget badge)
                        badge,
                      // Nor does the enabled list mean the config is complete:
                      // the backend auto-enables without validating required
                      // fields, so surface the same needs-configuration
                      // observation the catalog row shows. No dead action is
                      // added — this card only reports the truth.
                      if (readiness.needsAttention)
                        ConfigReadinessNotice(readiness: readiness),
                    ],
                  ),
                  trailing: installed.config != null &&
                          installed.config!.isNotEmpty
                      ? Tooltip(
                          message: tr('Has configuration'),
                          child: Icon(Icons.tune, size: 16),
                        )
                      : null,
                );
              }),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(tr('Refresh'), style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
