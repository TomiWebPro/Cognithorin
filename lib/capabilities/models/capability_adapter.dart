/// Defensive adapter from the current (v1) backend app records to canonical
/// capability models.
///
/// The backend is authoritative but currently v1: `config_schema` is a flat
/// list, `AppRecord.manifest` is an unvalidated JSON string, `AgentAppRecord`
/// carries no revision fields, and there is no agent-settings endpoint. This
/// adapter normalises those shapes without inventing backend state:
///
///   * secret fields arrive as `password` and become canonical `secret`;
///   * unrecognised keys are preserved in `unknownFields`;
///   * the decoded manifest *and* its original source string are kept so a
///     later host can re-interpret a descriptor it did not understand;
///   * malformed JSON and scalar echoes degrade to empty values instead of
///     throwing, so one bad row cannot take down a whole catalog load.
library;

import 'dart:convert';

import '../../l10n/l10n.dart';
import '../../services/api_service/models.dart';
import 'capability_descriptor.dart';
import 'capability_state.dart';
import 'field_schema.dart';

/// Result of deriving a capability's effective state: the state plus a reason
/// the UI can show ("hidden because …" is part of the world, not a detail).
class CapabilityStateResult {
  final CapabilityState state;
  final String reason;

  const CapabilityStateResult(this.state, this.reason);
}

class CapabilityAdapter {
  /// Decode a JSON object string tolerantly. A non-object, malformed or empty
  /// payload yields an empty map rather than throwing.
  static Map<String, dynamic> decodeObject(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // A malformed manifest is not a reason to drop the whole app: identity
      // still comes from AppRecord and the raw source is preserved.
    }
    return <String, dynamic>{};
  }

  /// Stable, deterministic fingerprint of the raw manifest. This is a local
  /// change-detection digest (FNV-1a), not a backend signature or a sha256.
  static String fingerprint(String raw) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(raw)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'fnv1a:${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// Build a canonical descriptor from an `AppRecord`.
  static CapabilityDescriptor adaptAppRecord(AppRecord record) {
    final raw = record.manifest;
    final decoded = decodeObject(raw);
    final source = decoded.isEmpty ? _fromRecord(record) : decoded;

    // Fill identity/execution hints that a minimal manifest did not declare.
    // Values actually present in the manifest always win.
    final identity = Map<String, dynamic>.from(source);
    identity.putIfAbsent('app_id', () => record.appId);
    identity.putIfAbsent('name', () => record.name);
    identity.putIfAbsent('description', () => record.description);
    identity.putIfAbsent('version', () => record.version);
    identity.putIfAbsent('author', () => record.author);
    identity.putIfAbsent('icon', () => record.icon);
    identity.putIfAbsent('timeout_seconds', () => record.timeoutSeconds);
    identity.putIfAbsent(
        'requires_confirmation', () => record.requiresConfirmation);
    // Unlike the descriptive metadata above, `is_available` is authoritative
    // backend state: it is an AppRecord column written by PUT /apps/{app_id}.
    // The manifest column is unvalidated v1 JSON and can carry a stale copy of
    // that flag. Letting the stale copy win would hide a global disable and
    // keep an unusable capability in the agent's world. Force the column value
    // into the identity (which also feeds the fingerprint used for cache
    // invalidation), exactly as the authoritative app id is forced below. The
    // original manifest stays verbatim in `rawManifest`/`rawManifestSource`.
    identity['is_available'] = record.isAvailable;

    // `AppRecord.app_id` is the authoritative backend key: every install,
    // config and enable route addresses a capability by that id, while the
    // manifest column is unvalidated v1 JSON. A stale/wrong `app_id` (or a v2
    // `plugin.id` that disagrees with the catalog row) must not give one
    // catalog row a second identity — that would fork it into a phantom
    // "available" capability and a "missing source" installation, hiding the
    // real installation from the agent. Force the authoritative id into
    // whichever shape `PluginIdentity.fromJson` reads; the original manifest
    // stays verbatim in `rawManifest`/`rawManifestSource` for reinterpretation.
    if (record.appId.isNotEmpty) {
      if (identity['plugin'] is Map) {
        final nested = Map<String, dynamic>.from(identity['plugin'] as Map);
        nested['id'] = record.appId;
        identity['plugin'] = nested;
      } else {
        identity['id'] = record.appId;
        identity['app_id'] = record.appId;
      }
    }

    final plugin = PluginIdentity.fromJson(identity);
    final tool = ToolSchema.fromJson(identity);
    final schemaVersion = _int(source['schema_version'], 1);
    // Availability comes from the authoritative AppRecord column, never from
    // the unvalidated manifest JSON (which may be stale or absent).
    final isAvailable = record.isAvailable;

    final installationFields = source.containsKey('installation_settings')
        ? _fields(_nestedList(source['installation_settings'], 'fields'))
        : _fields(source['config_schema']);

    final agentSettingsRaw = source['agent_settings'];
    final agentSettingsSections = AgentSettingsSection.parse(
      agentSettingsRaw is Map ? agentSettingsRaw['sections'] : agentSettingsRaw,
      fallbackAppId: plugin.id,
    );

    final ui = source['ui'] is Map
        ? Map<String, dynamic>.from(source['ui'] as Map)
        : <String, dynamic>{};

    final consumed = <String>{
      'app_id',
      'name',
      'description',
      'version',
      'author',
      'icon',
      'type',
      'directory',
      'parameters',
      'outputs',
      'requires_confirmation',
      'timeout_seconds',
      'config_schema',
      'is_available',
      'schema_version',
      'plugin',
      'tool',
      'installation_settings',
      'agent_settings',
      'permissions',
      'ui',
      'lifecycle',
      'events',
      'id',
      'created_at',
      'updated_at',
    };
    final unknown = Map<String, dynamic>.from(source)
      ..removeWhere((k, _) => consumed.contains(k));

    return CapabilityDescriptor(
      schemaVersion: schemaVersion,
      isAvailable: isAvailable,
      plugin: plugin,
      tool: tool,
      installationFields: installationFields,
      agentSettingsSections: agentSettingsSections,
      permissions: PermissionDescriptor.parse(source['permissions']),
      surfaces: SurfaceDescriptor.parse(ui['surfaces']),
      actions: ActionDescriptor.parse(ui['actions']),
      lifecycle: LifecycleDescriptor.fromJson(source),
      events: _stringList(source['events']),
      rawManifest: source,
      rawManifestSource: raw,
      rawManifestFingerprint: fingerprint(raw ?? jsonEncode(source)),
      // Fingerprint the merged source, not just the raw string: v1 keeps
      // availability/identity/execution hints on AppRecord columns, so a change
      // there must invalidate a cached snapshot even if the manifest is intact.
      effectiveFingerprint: fingerprint(jsonEncode(identity)),
      unknownFields: unknown,
    );
  }

  /// Build an installation from an `AgentAppRecord`.
  static CapabilityInstallation adaptAgentAppRecord(AgentAppRecord record) {
    final config = decodeObject(record.config);
    return CapabilityInstallation(
      appId: record.appId,
      agentId: record.agentId,
      isEnabled: record.isEnabled,
      config: config,
      rawConfigString: record.config,
      // v1 exposes no revision; keep null rather than fabricating one.
      configRevision: null,
      installedAt: record.installedAt,
      updatedAt: record.updatedAt,
    );
  }

  /// Return an installation safe to hand to UI consumers: values the
  /// descriptor declares secret are removed from [CapabilityInstallation.config]
  /// and the raw JSON string is dropped, because that string can embed the same
  /// plaintext credential.
  ///
  /// The v1 backend returns `AgentAppRecord.config` verbatim, so a `password`
  /// field's value can cross the wire even though the plugin contract says
  /// secrets are write-only and never returned. Removing them here — keyed only
  /// by the descriptor's declared secret fields, never by app id — keeps the
  /// canonical capability layer from becoming a second copy of a credential.
  /// Only the presence of a non-empty value is retained in
  /// [CapabilityInstallation.setSecretKeys], never the value itself.
  ///
  /// This does not mutate [installation] and is a no-op when the descriptor
  /// declares no secret fields.
  static CapabilityInstallation redactSecrets(
    CapabilityInstallation installation,
    CapabilityDescriptor descriptor,
  ) {
    final secretKeys = descriptor.installationFields
        .where((field) => field.secret)
        .map((field) => field.key)
        .toSet();
    if (secretKeys.isEmpty) return installation;

    final config = Map<String, dynamic>.from(installation.config);
    final setKeys = <String>{};
    for (final key in secretKeys) {
      final value = config.remove(key);
      if (value != null && value.toString().isNotEmpty) setKeys.add(key);
    }

    return CapabilityInstallation(
      appId: installation.appId,
      agentId: installation.agentId,
      isEnabled: installation.isEnabled,
      config: Map<String, dynamic>.unmodifiable(config),
      // The raw string may still contain the secret value; never carry it.
      rawConfigString: null,
      configRevision: installation.configRevision,
      installedAt: installation.installedAt,
      updatedAt: installation.updatedAt,
      setSecretKeys: Set<String>.unmodifiable(setKeys),
      // The set/unset signal was derived from config the backend actually
      // returned, so a required secret absent from it is truthfully unset —
      // not a guess about a backend that withholds values.
      secretsResolved: true,
    );
  }

  /// Return an installation safe to publish when no usable schema exists: the
  /// source descriptor is missing (the catalog row vanished while the
  /// installation remained), or its manifest is malformed/absent so the
  /// adapter could only rebuild identity from AppRecord columns.
  ///
  /// [redactSecrets] identifies secret keys from the descriptor. With no
  /// installation schema there is no way to tell a credential from an ordinary
  /// setting, yet the v1 backend echoes the whole config JSON — including any
  /// plaintext `password` value. Publishing it would leak a secret the host
  /// cannot even name, so the config, its raw JSON string and any derived
  /// set-state are withheld from the published view. Identity, enablement,
  /// revision and timestamps are preserved so the capability still exists in
  /// the world and its history stays explainable. Callers that keep the raw
  /// installation for change detection still see authoritative config changes;
  /// only the published snapshot is restricted.
  static CapabilityInstallation withholdConfig(
    CapabilityInstallation installation,
  ) =>
      CapabilityInstallation(
        appId: installation.appId,
        agentId: installation.agentId,
        isEnabled: installation.isEnabled,
        config: const <String, dynamic>{},
        rawConfigString: null,
        configRevision: installation.configRevision,
        installedAt: installation.installedAt,
        updatedAt: installation.updatedAt,
        setSecretKeys: const <String>{},
        // No schema identified the secrets, so there is no truthful set/unset
        // signal. A required secret must not be guessed as missing here.
        secretsResolved: false,
      );

  /// Derive the effective state from a descriptor and its optional
  /// installation. Pure logic: the registry applies this without network I/O.
  ///
  /// Priority: unavailable (source/incompatible) → available (not installed) →
  /// installed-disabled → needs-configuration → enabled. An uninstalled
  /// unavailable capability is reported unavailable, because it cannot be
  /// enabled at all.
  static CapabilityStateResult deriveState({
    required CapabilityDescriptor descriptor,
    CapabilityInstallation? installation,
  }) {
    if (descriptor.unsupported) {
      return CapabilityStateResult(
        CapabilityState.unavailable,
        tr('Descriptor not supported by this host: {0}. The installation is preserved but cannot be enabled.', [descriptor.unsupportedContributions().join('; ')]),
      );
    }
    if (!descriptor.isAvailable) {
      return CapabilityStateResult(
        CapabilityState.unavailable,
        tr('Capability source is missing, globally disabled or incompatible.'),
      );
    }
    if (installation == null) {
      return CapabilityStateResult(
        CapabilityState.available,
        tr('Present in the catalog but not installed for this agent.'),
      );
    }
    if (!installation.isEnabled) {
      return CapabilityStateResult(
        CapabilityState.installedDisabled,
        tr('Installed but disabled; settings and history remain inspectable.'),
      );
    }

    final missing = _missingRequired(descriptor, installation);
    final stale = _staleEnumValues(descriptor, installation);
    final mistyped = _invalidTypedValues(descriptor, installation);
    final outOfRange = _outOfRangeValues(descriptor, installation);
    if (missing.isNotEmpty ||
        stale.isNotEmpty ||
        mistyped.isNotEmpty ||
        outOfRange.isNotEmpty) {
      // A field can fail several checks at once (for example a stale choice
      // that is also outside the declared bounds). Name it once, not twice.
      final invalid = <String>{...stale, ...mistyped, ...outOfRange}.join(', ');
      final problems = <String>[
        if (missing.isNotEmpty)
          tr('missing required settings: {0}', [missing.join(', ')]),
        if (invalid.isNotEmpty) tr('invalid settings: {0}', [invalid]),
      ];
      return CapabilityStateResult(
        CapabilityState.needsConfiguration,
        tr('Installed but {0}.', [problems.join('; ')]),
      );
    }
    return CapabilityStateResult(
      CapabilityState.enabled,
      tr('Installed, enabled and configuration satisfied.'),
    );
  }

  /// Stored (or defaulted) values that the descriptor's own enum choices no
  /// longer offer. The v1 backend stores config as unvalidated JSON: a manifest
  /// update can remove a choice while the installation keeps the old value.
  /// Reporting that capability as `enabled` would put an invalid configuration
  /// into the agent's live world (VISION acceptance #15), so it is named here
  /// and reported as `needs_configuration` instead of being silently coerced.
  ///
  /// Only constraints the descriptor itself declares are checked — no policy or
  /// business rule is evaluated locally, and no backend state is invented.
  /// Secrets are skipped: their values are write-only and never returned.
  static List<String> _staleEnumValues(
    CapabilityDescriptor descriptor,
    CapabilityInstallation installation,
  ) {
    final stale = <String>[];
    for (final field in descriptor.installationFields) {
      // v1 declares choices as `type: string` plus an `enum` list; v2 uses
      // `type: enum` plus `options`. Both normalise to a non-empty [options],
      // so the choices — not the declared type — decide whether a constraint
      // exists. A plain string field has no choices and cannot drift here.
      if (field.secret || field.options.isEmpty) continue;
      final value = installation.config.containsKey(field.key)
          ? installation.config[field.key]
          : field.defaultValue;
      if (value == null) continue;
      if (!field.options.any((option) => _sameWireValue(option.value, value))) {
        stale.add(field.key);
      }
    }
    return stale;
  }

  /// Stored (or defaulted) values whose shape contradicts the field type the
  /// descriptor declares. The v1 backend stores config as unvalidated JSON and
  /// does not revalidate it after a manifest retype; reporting such a
  /// capability as `enabled` would put a value the descriptor says cannot work
  /// into the agent's live world (VISION acceptance #15).
  ///
  /// Only mechanical, shape-level checks of constraints the descriptor itself
  /// declares are applied — no policy or business rule is evaluated locally,
  /// and no backend state is invented. The v1 wire is loosely typed (handlers
  /// coerce numeric and boolean-like strings), so those coercible scalars stay
  /// valid; only values that cannot represent the declared type at all are
  /// reported. Secrets are skipped: they are write-only and never returned.
  static List<String> _invalidTypedValues(
    CapabilityDescriptor descriptor,
    CapabilityInstallation installation,
  ) {
    final invalid = <String>[];
    for (final field in descriptor.installationFields) {
      if (field.secret || field.type == CapabilityFieldType.unknown) continue;
      final value = installation.config.containsKey(field.key)
          ? installation.config[field.key]
          : field.defaultValue;
      if (value == null || (value is String && value.isEmpty)) continue;
      if (!_valueFitsDeclaredType(value, field.type)) invalid.add(field.key);
    }
    return invalid;
  }

  /// Stored (or defaulted) values that violate a constraint the descriptor
  /// itself declares: numeric bounds, string length/pattern and list item
  /// counts. The v1 backend stores config as unvalidated JSON and does not
  /// revalidate it after a manifest tightens a constraint; reporting such a
  /// capability as `enabled` would put a value the descriptor says is invalid
  /// into the agent's live world (VISION acceptance #15).
  ///
  /// These are the same mechanical, descriptor-declared checks the settings
  /// renderer applies, so the registry and the form agree on validity. No
  /// policy or business rule is evaluated locally and no backend state is
  /// invented. Secrets are skipped: their values are write-only and never
  /// returned. A malformed pattern is ignored rather than crashing the load.
  static List<String> _outOfRangeValues(
    CapabilityDescriptor descriptor,
    CapabilityInstallation installation,
  ) {
    final invalid = <String>[];
    for (final field in descriptor.installationFields) {
      if (field.secret || field.type == CapabilityFieldType.unknown) continue;
      final value = installation.config.containsKey(field.key)
          ? installation.config[field.key]
          : field.defaultValue;
      if (value == null) continue;

      // The v1 wire is loosely typed: a numeric choice may be stored as a
      // string. Judge the parsed number, never the raw representation.
      final number = value is num
          ? value
          : (value is String ? num.tryParse(value) : null);
      if (number != null) {
        if (field.min != null && number < field.min!) {
          invalid.add(field.key);
          continue;
        }
        if (field.max != null && number > field.max!) {
          invalid.add(field.key);
          continue;
        }
      }

      if (value is String) {
        if (field.minLength != null && value.length < field.minLength!) {
          invalid.add(field.key);
          continue;
        }
        if (field.maxLength != null && value.length > field.maxLength!) {
          invalid.add(field.key);
          continue;
        }
        if (field.pattern != null && field.pattern!.isNotEmpty) {
          try {
            if (!RegExp(field.pattern!).hasMatch(value)) invalid.add(field.key);
          } catch (_) {
            // A malformed descriptor pattern is ignored, never a load failure.
          }
        }
      }

      if (value is List) {
        if (field.minItems != null && value.length < field.minItems!) {
          invalid.add(field.key);
        } else if (field.maxItems != null && value.length > field.maxItems!) {
          invalid.add(field.key);
        }
      }
    }
    return invalid;
  }

  /// Whether a stored value can represent [type] on the loosely typed v1 wire.
  static bool _valueFitsDeclaredType(Object? value, CapabilityFieldType type) {
    switch (type) {
      case CapabilityFieldType.json:
        // A JSON field may hold any JSON shape; the backend validates content.
        return true;
      case CapabilityFieldType.hostList:
      case CapabilityFieldType.stringList:
        return value is List;
      case CapabilityFieldType.integer:
      case CapabilityFieldType.number:
      case CapabilityFieldType.duration:
        if (value is num) return true;
        if (value is String) return num.tryParse(value) != null;
        // `bool` is not a `num` in Dart and cannot represent a numeric setting.
        return false;
      case CapabilityFieldType.string:
      case CapabilityFieldType.path:
      case CapabilityFieldType.directory:
      case CapabilityFieldType.boolean:
      case CapabilityFieldType.enumeration:
        // Scalar on the wire. Loose scalar coercions are tolerated (v1 handlers
        // coerce strings and booleans), but a collection can never be a scalar
        // setting, so a manifest retype cannot leave a stale object visible as
        // a valid value.
        return value is! List && value is! Map;
      case CapabilityFieldType.secret:
      case CapabilityFieldType.unknown:
        // Never judge a write-only secret or an unrecognised type.
        return true;
    }
  }

  /// Cross-type equality for the loose wire values the unvalidated backend
  /// emits (a numeric choice can be stored as a string and vice versa). This
  /// matches the comparison the settings renderer uses, so the registry and the
  /// form agree on whether a stored choice is still valid.
  static bool _sameWireValue(Object? a, Object? b) {
    if (a == b) return true;
    if (a is num && b is num) return a.toDouble() == b.toDouble();
    if (a == null || b == null) return false;
    return a.toString() == b.toString();
  }

  /// Required fields whose *effective* value is missing or empty.
  /// A declared default is only a fallback for a key the installation does not
  /// store: a stored value — even an explicitly cleared one — is authoritative
  /// and must be checked, or a required field with a default could never move
  /// the capability to `needs_configuration`. Secret values are write-only and
  /// never returned, so a required secret is assumed satisfied rather than
  /// guessed as missing — except when the adapter has a truthful set/unset
  /// signal for the descriptor's secrets (derived from config the v1 backend
  /// actually echoed). A required secret that signal says is unset cannot be
  /// reported as `enabled` without putting an unusable capability in the
  /// agent's live world (VISION acceptance #15).
  static List<String> _missingRequired(
    CapabilityDescriptor descriptor,
    CapabilityInstallation installation,
  ) {
    final missing = <String>[];
    for (final field in descriptor.installationFields) {
      if (!field.required) continue;
      if (field.secret) {
        // Judge a secret only when the host actually resolved its set state.
        // Withholding config because no schema could identify secrets leaves
        // `secretsResolved` false, so no state is invented from that silence.
        if (installation.secretsResolved &&
            !installation.setSecretKeys.contains(field.key)) {
          missing.add(field.key);
        }
        continue;
      }
      final value = installation.config.containsKey(field.key)
          ? installation.config[field.key]
          : field.defaultValue;
      if (value == null ||
          (value is String && value.trim().isEmpty) ||
          (value is List && value.isEmpty) ||
          (value is Map && value.isEmpty)) {
        missing.add(field.key);
      }
    }
    return missing;
  }

  static Map<String, dynamic> _fromRecord(AppRecord record) => <String, dynamic>{
        'app_id': record.appId,
        'name': record.name,
        'description': record.description,
        'version': record.version,
        'author': record.author,
        'icon': record.icon,
        'timeout_seconds': record.timeoutSeconds,
        'requires_confirmation': record.requiresConfirmation,
        'is_available': record.isAvailable,
      };

  static List<FieldSchema> _fields(Object? v) {
    if (v is! List) return const [];
    return v
        .whereType<Map>()
        .map((e) => FieldSchema.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static List<Object?> _nestedList(Object? parent, String key) {
    if (parent is! Map) return const [];
    final v = parent[key];
    return v is List ? v : const [];
  }

  static List<String> _stringList(Object? v) {
    if (v is List) return v.map((e) => e.toString()).toList();
    if (v == null) return const [];
    return [v.toString()];
  }

  static int _int(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }
}
