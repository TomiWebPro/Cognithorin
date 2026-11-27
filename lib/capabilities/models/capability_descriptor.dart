/// Versioned capability descriptor model.
///
/// A descriptor is the host's canonical view of a backend app manifest. It is
/// built defensively by `CapabilityAdapter` from either a v1 manifest JSON
/// string (`AppRecord.manifest`) or a v2-shaped descriptor object. Fields the
/// host does not understand are kept in [unknownFields], and the decoded source
/// JSON is kept in [rawManifest] so a later host can re-interpret it.
library;

import 'field_schema.dart';

/// Plugin identity, derived from `app_id`/`name`/… in v1 or `plugin.*` in v2.
class PluginIdentity {
  final String id;
  final String name;
  final String version;
  final String author;
  final String icon;
  final String description;
  final String license;
  final int api;
  final String minHost;
  final String maxHost;

  const PluginIdentity({
    this.id = '',
    this.name = '',
    this.version = '1.0.0',
    this.author = 'system',
    this.icon = '◆',
    this.description = '',
    this.license = '',
    this.api = 0,
    this.minHost = '',
    this.maxHost = '',
  });

  static PluginIdentity fromJson(Map<String, dynamic> json) {
    // v2 nests identity under `plugin`; v1 keeps it at the top level.
    final p = json['plugin'] is Map
        ? Map<String, dynamic>.from(json['plugin'] as Map)
        : json;
    return PluginIdentity(
      id: (p['id'] ?? p['app_id'] ?? '').toString(),
      name: (p['name'] ?? '').toString(),
      version: (p['version'] ?? '1.0.0').toString(),
      author: (p['author'] ?? 'system').toString(),
      icon: (p['icon'] ?? '◆').toString(),
      description: (p['description'] ?? '').toString(),
      license: (p['license'] ?? '').toString(),
      api: _int(p['api'], 0),
      minHost: (p['min_host'] ?? '').toString(),
      maxHost: (p['max_host'] ?? '').toString(),
    );
  }

  static int _int(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }
}

/// The agent-facing tool surface: `parameters`/`outputs` plus execution hints.
class ToolSchema {
  final List<FieldSchema> parameters;
  final List<FieldSchema> outputs;
  final int timeoutSeconds;
  final bool requiresConfirmation;

  const ToolSchema({
    this.parameters = const [],
    this.outputs = const [],
    this.timeoutSeconds = 30,
    this.requiresConfirmation = false,
  });

  static ToolSchema fromJson(Map<String, dynamic> json) {
    // v1 keeps tool params at the top level; v2 nests them under `tool`.
    final t = json['tool'] is Map
        ? Map<String, dynamic>.from(json['tool'] as Map)
        : json;
    return ToolSchema(
      parameters: _fields(t['parameters']),
      outputs: _fields(t['outputs']),
      timeoutSeconds: _int(t['timeout_seconds'], 30),
      requiresConfirmation: _bool(t['requires_confirmation']),
    );
  }

  static List<FieldSchema> _fields(Object? v) {
    if (v is! List) return const [];
    return v
        .whereType<Map>()
        .map((e) => FieldSchema.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static int _int(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  static bool _bool(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final s = v.toLowerCase();
      return s == 'true' || s == '1' || s == 'yes';
    }
    return false;
  }
}

/// A declared permission the host must show next to the capability.
class PermissionDescriptor {
  final String id;
  final String label;
  final String reason;
  final bool defaultAllowed;
  final Map<String, dynamic> raw;

  const PermissionDescriptor({
    this.id = '',
    this.label = '',
    this.reason = '',
    this.defaultAllowed = false,
    this.raw = const {},
  });

  static List<PermissionDescriptor> parse(Object? v) {
    if (v is! List) return const [];
    return v.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      return PermissionDescriptor(
        id: (m['id'] ?? '').toString(),
        label: (m['label'] ?? '').toString(),
        reason: (m['reason'] ?? '').toString(),
        defaultAllowed: m['default'] == true ||
            m['default'].toString().toLowerCase() == 'true',
        raw: m,
      );
    }).toList();
  }
}

/// A declarative world pane contributed by the plugin.
class SurfaceDescriptor {
  final String id;
  final String type;
  final String label;
  final int order;
  final List<String> visibleStates;
  final Map<String, dynamic> data;
  final Map<String, dynamic> raw;

  const SurfaceDescriptor({
    this.id = '',
    this.type = '',
    this.label = '',
    this.order = 0,
    this.visibleStates = const [],
    this.data = const {},
    this.raw = const {},
  });

  static List<SurfaceDescriptor> parse(Object? v) {
    if (v is! List) return const [];
    return v.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      final when = m['visible_when'];
      List<String> states = const [];
      if (when is Map && when['state'] != null) {
        final s = when['state'];
        states = s is List
            ? s.map((x) => x.toString()).toList()
            : [s.toString()];
      }
      return SurfaceDescriptor(
        id: (m['id'] ?? '').toString(),
        type: (m['type'] ?? '').toString(),
        label: (m['label'] ?? '').toString(),
        order: m['order'] is num ? (m['order'] as num).toInt() : 0,
        visibleStates: states,
        data: m['data'] is Map
            ? Map<String, dynamic>.from(m['data'] as Map)
            : <String, dynamic>{},
        raw: m,
      );
    }).toList();
  }
}

/// A human-invokable operation contributed by the plugin.
class ActionDescriptor {
  final String id;
  final String type;
  final String label;
  final String submitLabel;
  final String wake;
  final List<String> visibleStates;
  final List<FieldSchema> params;
  final Map<String, dynamic> raw;

  const ActionDescriptor({
    this.id = '',
    this.type = '',
    this.label = '',
    this.submitLabel = '',
    this.wake = '',
    this.visibleStates = const [],
    this.params = const [],
    this.raw = const {},
  });

  static List<ActionDescriptor> parse(Object? v) {
    if (v is! List) return const [];
    return v.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      final when = m['visible_when'];
      List<String> states = const [];
      if (when is Map && when['state'] != null) {
        final s = when['state'];
        states = s is List
            ? s.map((x) => x.toString()).toList()
            : [s.toString()];
      }
      final params = m['params'];
      return ActionDescriptor(
        id: (m['id'] ?? '').toString(),
        type: (m['type'] ?? '').toString(),
        label: (m['label'] ?? '').toString(),
        submitLabel: (m['submit_label'] ?? '').toString(),
        wake: (m['wake'] ?? '').toString(),
        visibleStates: states,
        params: params is List
            ? params
                .whereType<Map>()
                .map((p) => FieldSchema.fromJson(Map<String, dynamic>.from(p)))
                .toList()
            : const [],
        raw: m,
      );
    }).toList();
  }
}

/// A plugin-contributed section of the agent settings surface.
class AgentSettingsSection {
  final String id;
  final String scope;
  final String? appId;
  final String label;
  final List<FieldSchema> fields;
  final Map<String, dynamic> raw;

  const AgentSettingsSection({
    this.id = '',
    this.scope = 'app',
    this.appId,
    this.label = '',
    this.fields = const [],
    this.raw = const {},
  });

  static List<AgentSettingsSection> parse(Object? v, {String? fallbackAppId}) {
    if (v is! List) return const [];
    return v.whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      final fields = m['fields'];
      return AgentSettingsSection(
        id: (m['id'] ?? '').toString(),
        scope: (m['scope'] ?? 'app').toString(),
        appId: m['app_id']?.toString() ?? fallbackAppId,
        label: (m['label'] ?? '').toString(),
        fields: fields is List
            ? fields
                .whereType<Map>()
                .map((f) => FieldSchema.fromJson(Map<String, dynamic>.from(f)))
                .toList()
            : const [],
        raw: m,
      );
    }).toList();
  }
}

/// Lifecycle hints from a v2 descriptor. Absent values stay at their
/// conservative defaults; nothing here is executed by the client.
class LifecycleDescriptor {
  final bool autoEnable;
  final String disableBehavior;
  final String uninstallData;

  const LifecycleDescriptor({
    this.autoEnable = false,
    this.disableBehavior = '',
    this.uninstallData = '',
  });

  static LifecycleDescriptor fromJson(Map<String, dynamic> json) {
    final l = json['lifecycle'] is Map
        ? Map<String, dynamic>.from(json['lifecycle'] as Map)
        : <String, dynamic>{};
    return LifecycleDescriptor(
      autoEnable: l['auto_enable'] == true,
      disableBehavior: (l['disable_behavior'] ?? '').toString(),
      uninstallData: (l['uninstall_data'] ?? '').toString(),
    );
  }
}

/// Canonical capability descriptor.
class CapabilityDescriptor {
  final int schemaVersion;
  final bool isAvailable;
  final PluginIdentity plugin;
  final ToolSchema tool;
  final List<FieldSchema> installationFields;
  final List<AgentSettingsSection> agentSettingsSections;
  final List<PermissionDescriptor> permissions;
  final List<SurfaceDescriptor> surfaces;
  final List<ActionDescriptor> actions;
  final LifecycleDescriptor lifecycle;
  final List<String> events;
  final Map<String, dynamic> rawManifest;

  /// The original manifest JSON string, preserved verbatim so a later host can
  /// re-interpret a descriptor it did not understand. `null` when the backend
  /// supplied no manifest at all.
  final String? rawManifestSource;
  final String rawManifestFingerprint;

  /// Local digest of the *effective* descriptor source: the decoded manifest
  /// merged with the authoritative AppRecord fields the adapter filled in
  /// (identity, availability, execution hints). Unlike [rawManifestFingerprint]
  /// this changes when a top-level record field changes while the v1 manifest
  /// column is untouched, so a cached snapshot cannot hide a backend change.
  final String effectiveFingerprint;
  final Map<String, dynamic> unknownFields;

  const CapabilityDescriptor({
    this.schemaVersion = 1,
    this.isAvailable = true,
    this.plugin = const PluginIdentity(),
    this.tool = const ToolSchema(),
    this.installationFields = const [],
    this.agentSettingsSections = const [],
    this.permissions = const [],
    this.surfaces = const [],
    this.actions = const [],
    this.lifecycle = const LifecycleDescriptor(),
    this.events = const [],
    this.rawManifest = const {},
    this.rawManifestSource,
    this.rawManifestFingerprint = '',
    this.effectiveFingerprint = '',
    this.unknownFields = const {},
  });

  /// Every declared contribution this host cannot render, named explicitly so
  /// a renderer can show "unsupported by this client" instead of silently
  /// dropping or coercing it. Empty means the whole descriptor is renderable.
  ///
  /// This checks contributions, not just [schemaVersion]: a descriptor that
  /// declares a supported version can still introduce an unknown field,
  /// surface or action type. Every *host-rendered* field list is inspected —
  /// installation settings, plugin-contributed agent settings and human action
  /// params all become UI forms. Tool parameters/outputs are deliberately out
  /// of scope: they are the agent-facing schema, not host-rendered fields (v1
  /// manifests legitimately declare output type `list`).
  List<String> unsupportedContributions() {
    final out = <String>[];
    if (!CapabilityAdapterSupport.schemaVersions.contains(schemaVersion)) {
      out.add('descriptor schema_version $schemaVersion');
    }
    out.addAll(_unsupportedHostBounds(plugin));
    out.addAll(_unsupportedFieldContributions(installationFields));

    // Agent-settings fields are rendered by the settings composer. An unknown
    // type there must not be silently dropped just because the installation
    // fields all parse. Prefix with the section so the UI can name the part.
    for (final section in agentSettingsSections) {
      for (final part in _unsupportedFieldContributions(section.fields)) {
        out.add('agent setting ${section.id}: $part');
      }
    }

    for (final surface in surfaces) {
      if (!CapabilityAdapterSupport.surfaceTypes.contains(surface.type)) {
        out.add("surface '${surface.id}' type '${surface.type}'");
      }
    }
    for (final action in actions) {
      if (!CapabilityAdapterSupport.actionTypes.contains(action.type)) {
        out.add("action '${action.id}' type '${action.type}'");
      }
      // Action params are rendered as human action forms, so an unknown field
      // type/apply/condition here is just as unsupported as in settings.
      for (final part in _unsupportedFieldContributions(action.params)) {
        out.add('action ${action.id} param: $part');
      }
    }
    return out;
  }

  /// Host compatibility declared by the plugin (`min_host`/`max_host`) is a
  /// version dimension separate from `schema_version`, field types and surfaces
  /// (CAPABILITY_PLUGIN_API.md §12). A descriptor that requires a newer — or
  /// older — host than this one cannot be rendered, so it is named explicitly
  /// rather than silently enabled. An absent bound declares no constraint; an
  /// unparseable one is reported instead of being treated as a pass.
  static List<String> _unsupportedHostBounds(PluginIdentity plugin) {
    const host = CapabilityAdapterSupport.hostVersion;
    final out = <String>[];
    if (plugin.minHost.isNotEmpty) {
      final cmp = _compareHostVersions(plugin.minHost, host);
      if (cmp == null) {
        out.add("plugin declares invalid host bound '${plugin.minHost}'");
      } else if (cmp > 0) {
        out.add('plugin requires host ${plugin.minHost} or newer (this host $host)');
      }
    }
    if (plugin.maxHost.isNotEmpty) {
      final cmp = _compareHostVersions(plugin.maxHost, host);
      if (cmp == null) {
        out.add("plugin declares invalid host bound '${plugin.maxHost}'");
      } else if (cmp < 0) {
        out.add('plugin requires host ${plugin.maxHost} or older (this host $host)');
      }
    }
    return out;
  }

  /// Compare two dotted numeric versions segment by segment, padding missing
  /// trailing segments with zero. Returns `null` when either value cannot be
  /// parsed, so an unknown bound is never silently treated as compatible.
  static int? _compareHostVersions(String a, String b) {
    final left = _hostSegments(a);
    final right = _hostSegments(b);
    if (left == null || right == null) return null;
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final x = i < left.length ? left[i] : 0;
      final y = i < right.length ? right[i] : 0;
      if (x != y) return x < y ? -1 : 1;
    }
    return 0;
  }

  static List<int>? _hostSegments(String raw) {
    // Strip an optional pre-release/build suffix so `1.2.3-beta` and
    // `1.2.3+4` compare by their numeric core.
    final core = raw.trim().split(RegExp(r'[+\-]')).first;
    if (core.isEmpty) return null;
    final out = <int>[];
    for (final part in core.split('.')) {
      if (part.isEmpty) return null;
      final segment = int.tryParse(part);
      if (segment == null) return null;
      out.add(segment);
    }
    return out.isEmpty ? null : out;
  }

  /// Unsupported parts of a single host-rendered field list. Absent `apply` is
  /// normalised to `unknown` too; only a *declared* timing the host does not
  /// understand is reported, so a plain field is never flagged.
  static List<String> _unsupportedFieldContributions(
      Iterable<FieldSchema> fields) {
    final out = <String>[];
    for (final field in fields) {
      if (!CapabilityAdapterSupport.fieldTypes.contains(field.type.wireName)) {
        out.add("field '${field.key}' type '${field.rawType}'");
      }
      if (field.rawApply.isNotEmpty &&
          !CapabilityAdapterSupport.applyTimings.contains(field.rawApply)) {
        out.add("field '${field.key}' apply '${field.rawApply}'");
      }
      for (final condition in [
        field.visibleWhen,
        field.requiredWhen,
        field.enabledWhen,
      ]) {
        // Conditions may nest operators under `all`/`any`/`not` (§5.2). Check
        // every declared operator, not just the top-level one, so a newer
        // operator cannot hide below a boolean node and be rendered as if the
        // host understood it.
        for (final op in condition?.allOps() ?? const <String>[]) {
          if (!CapabilityAdapterSupport.conditionOps.contains(op)) {
            out.add("condition op '$op'");
          }
        }
      }
    }
    return out;
  }

  /// True when any declared part of this descriptor cannot be rendered. Such a
  /// capability must be shown as unsupported/unavailable, never silently
  /// dropped or coerced.
  bool get unsupported => unsupportedContributions().isNotEmpty;
}

/// The contributions this host understands, mirroring the `host_contract`
/// advertised by `GET /capabilities` (CAPABILITY_PLUGIN_API.md §3, §5.1, §7.2).
/// Kept as data so a later host can widen support without changing model shape.
class CapabilityAdapterSupport {
  /// The host contract version this client implements. Separate from the app
  /// package version because descriptor compatibility negotiates against the
  /// host, not against the release channel (CAPABILITY_PLUGIN_API.md §12).
  static const String hostVersion = '1.0.0';

  static const int maxSchemaVersion = 2;
  static const Set<int> schemaVersions = {1, 2};

  /// Canonical wire names only. v1 `password` is normalised to `secret` by the
  /// adapter, so it is intentionally absent here.
  static const Set<String> fieldTypes = {
    'string',
    'secret',
    'integer',
    'number',
    'boolean',
    'enum',
    'path',
    'directory',
    'host_list',
    'string_list',
    'duration',
    'json',
  };
  static const Set<String> applyTimings = {
    'immediate',
    'next_turn',
    'restart',
    'enable',
    'never',
  };
  static const Set<String> conditionOps = {
    'eq',
    'neq',
    'in',
    'not_in',
    'exists',
    'matches',
    'gt',
    'lt',
  };
  static const Set<String> surfaceTypes = {
    'status',
    'messages',
    'table',
    'timeline',
    'detail',
  };
  static const Set<String> actionTypes = {'form', 'message', 'button'};
}
