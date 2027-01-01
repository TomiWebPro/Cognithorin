/// Declared agent-settings schema models.
///
/// There is no backend agent-settings-schema endpoint yet, so this module is fed
/// by a declared schema map (see `test/capabilities/agent_settings/fixtures`).
/// The backend is authoritative: every value, source, lock and derived flag is
/// read from that map. The client invents no defaults and no app identity —
/// app sections are recognised only by their declared `scope: app` / `app_id`.
library;

import '../../l10n/l10n.dart';

/// Where a settings field is declared. Core keys are reserved by the backend;
/// app keys are namespaced as `app.<plugin_id>.<key>`.
///
/// `unsupported` is the unknown-safe bucket (CAPABILITY_PLUGIN_API.md §2 rule 3):
/// a section declaring a scope this host does not understand must be shown as
/// unsupported, never silently relabelled as `core`. Relabelling is not cosmetic
/// here — a non-core contribution carrying a writable core key would otherwise
/// get an editor and be saved through `PUT /agents/{id}`, pretending to write a
/// setting whose scope the client does not understand.
enum SettingsScope { core, app, unsupported }

/// Field types this client can render honestly (CAPABILITY_PLUGIN_API.md §5.1,
/// `host_contract.field_types`). A backend schema may declare a newer type;
/// until `GET /capabilities` exists this is the declared host capability set.
/// Unknown types are never coerced into a text box: they degrade to a
/// read-only raw value with an explicit unsupported badge.
const Set<String> hostSupportedFieldTypes = <String>{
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

bool _asBool(Object? value, {required bool fallback}) =>
    value is bool ? value : fallback;

int _asInt(Object? value, {required int fallback}) =>
    value is int ? value : fallback;

/// Descriptor `order` is a backend-owned host hint (CAPABILITY_PLUGIN_API.md §5,
/// `order: 10`; §7.3: a stable order comes from the descriptor). Accept the
/// numeric forms JSON can carry, but never invent an order for a value that is
/// not numeric — a missing/invalid order falls back to declaration order.
int? _asOrder(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _asString(Object? value, {required String fallback}) =>
    value is String ? value : fallback;

/// Field-level validation messages as sent on a resolved field's `problems`
/// (or `warnings`) list. Backend strings and `{code, message}` maps are
/// carried verbatim; unknown shapes are skipped rather than turned into a
/// fabricated reason.
List<String> _parseProblems(Object? raw) {
  if (raw is! List) return const <String>[];
  final problems = <String>[];
  for (final entry in raw) {
    final text = switch (entry) {
      final String s => s,
      final Map<String, dynamic> m => m['message'] is String
          ? m['message'] as String
          : m['code'] is String
              ? m['code'] as String
              : null,
      _ => null,
    };
    if (text != null && text.isNotEmpty) problems.add(text);
  }
  return List<String>.unmodifiable(problems);
}

/// A declared option of an `enum` field (`{value, label}` from the field
/// descriptor). The label and value are backend-owned; the client never
/// invents either, so a newer contribution cannot be coerced into a fake
/// choice (CAPABILITY_PLUGIN_API.md §5.1).
class SettingsFieldOption {
  final Object? value;
  final String label;

  const SettingsFieldOption({required this.value, required this.label});

  /// The declared value as text, used as a dropdown key. The original value
  /// object is kept so a write sends the backend type, not a display string.
  String get valueText => value?.toString() ?? '';
}

List<SettingsFieldOption> _parseOptions(Object? raw) {
  if (raw is! List) return const <SettingsFieldOption>[];
  final options = <SettingsFieldOption>[];
  for (final entry in raw) {
    if (entry is Map<String, dynamic> && entry.containsKey('value')) {
      options.add(SettingsFieldOption(
        value: entry['value'],
        label: _asString(
          entry['label'],
          fallback: _asString(entry['value'], fallback: ''),
        ),
      ));
    }
  }
  return List<SettingsFieldOption>.unmodifiable(options);
}

/// `locked_by` is declared as a list of layer names on a field descriptor
/// (CAPABILITY_PLUGIN_API.md §5, e.g. `["global_policy"]`). Carry only the
/// non-empty strings the backend declared: a malformed entry is skipped, never
/// turned into a fabricated layer. A scalar is not a declared list of layers,
/// so it is ignored rather than coerced.
List<String> _parseLockLayers(Object? raw) {
  if (raw is! List) return const <String>[];
  final layers = <String>[];
  for (final entry in raw) {
    if (entry is String && entry.isNotEmpty) layers.add(entry);
  }
  return List<String>.unmodifiable(layers);
}

/// A single resolved field as declared by the backend schema.
///
/// `source`, `locked`, `derived` and `apply` are carried verbatim from the
/// schema so the UI can explain why a value is in effect. `derived` is true
/// when the field declares it or when its source is `derived`.
class ResolvedSettingsField {
  final String key;
  final String type;
  final String label;
  final Object? value;
  final String source;
  final bool locked;
  final String? lockedReason;

  /// Which backend layer(s) locked this value (`locked_by` in the field
  /// descriptor, CAPABILITY_PLUGIN_API.md §5). `locked_reason` is prose; this
  /// names the layer that applied the lock. Both are backend-owned and echoed
  /// verbatim so the user can answer "why is this locked / who locked it"
  /// without the host inventing a layer for a field that declared none.
  final List<String> lockedBy;
  final bool derived;
  final String? apply;
  final String? description;

  /// The backend-declared render order of this field within its section
  /// (CAPABILITY_PLUGIN_API.md §5 `order`, §7.3 "stable order from the
  /// descriptor"). It is a host hint, never a value the client invents: an
  /// absent or non-numeric declaration leaves [order] null so the composer
  /// falls back to the schema's declaration order. The composer uses it to
  /// keep the surface predictable when a plugin reorders or adds fields,
  /// instead of reshuffling around raw map insertion order.
  final int? order;

  /// Secrets are write-only: the backend never returns their value. `is_set`
  /// is the only honest signal of whether one exists, so it must be carried
  /// from the resolved schema rather than inferred from the null value.
  final bool isSet;

  /// Whether the backend considers the stored value valid for the current
  /// descriptor/policy. Backend-authoritative: absent means valid; the client
  /// never validates locally (CAPABILITY_PLUGIN_API.md §5.3). A preserved but
  /// invalid app value must stay visible *with* its error instead of being
  /// shown as if it were in effect (VISION principle 10).
  final bool valid;

  /// Declared choices for an `enum` field. Empty for every other type, and
  /// empty for an enum whose backend omitted its options — in that case the
  /// host must not offer a dropdown it would have to invent choices for.
  final List<SettingsFieldOption> options;

  /// Human-readable, field-level reasons the value is invalid. Mirrored
  /// verbatim from the backend's `problems`/`warnings` list; the client never
  /// invents a reason (ACHIEVING_VISION.md §5.3).
  final List<String> problems;

  /// True when the backend resolved this value from a temporary runtime layer
  /// (`source: runtime_override`, CAPABILITY_PLUGIN_API.md §7.1). The runtime
  /// layer is never persisted: for agent settings ACHIEVING_VISION.md §5.2 puts
  /// it *after* the agent override and marks it read-only. A PUT writes the
  /// agent record, which cannot change the runtime value still in effect, so
  /// offering an editor here would pretend to save a change that never applies.
  /// Driven only by the declared source — the host never infers a runtime layer
  /// from an absent or unrelated one.
  bool get runtimeOverride => source == 'runtime_override';

  /// True for a value the backend preserved after a plugin update removed its
  /// field (`unknown_fields`). A key the current schema no longer declares has
  /// no write route, so it must stay read-only; the host never offers a control
  /// that would silently rewrite it (ACHIEVING_VISION.md §11).
  final bool legacy;

  /// Whether the backend resolved this field as visible. Conditions are
  /// evaluated server-side and returned as a plain boolean — the client does
  /// not reimplement policy (CAPABILITY_PLUGIN_API.md §5.2). A field the
  /// backend hides must not be rendered as if it were in effect; absence of
  /// the flag means visible, so an older backend still shows its fields.
  final bool visible;

  /// Whether the backend declares this field as requiring a value. The client
  /// reports it verbatim as part of the resolved-field contract
  /// (ACHIEVING_VISION.md §5.2: value, source, locked, locked_reason, visible,
  /// required, valid, apply, is_set) — it never validates locally. Absence of
  /// the flag means optional, matching `valid`/`visible` so an older backend
  /// that omits it keeps working.
  final bool required;

  /// When the backend last changed this value, carried verbatim from the
  /// resolved field (`last_changed_at` in CAPABILITY_PLUGIN_API.md §7.1,
  /// `updated_at` in ACHIEVING_VISION.md §11). A write-only secret never
  /// returns its value, so this timestamp plus `is_set` is the only honest way
  /// to answer "was it set, and when — including by another device?". It is
  /// backend-owned metadata: the client never invents or reformats a date, so a
  /// schema that omits it stays unaffected.
  final String? lastChangedAt;

  /// Deprecation metadata from the declared field descriptor
  /// (CAPABILITY_PLUGIN_API.md §5 and §12: `deprecated`, `replaced_by`,
  /// `sunset_at`). A deprecated field still has an effective value — the
  /// backend decides when it stops applying — so the host never drops or
  /// rewrites it. It only reports the declaration so the user can explain why
  /// a value is on its way out and what replaces it. Strings are carried
  /// verbatim and echoed as-is: an older schema that omits them is unaffected.
  final bool deprecated;
  final String? replacedBy;
  final String? sunsetAt;

  const ResolvedSettingsField({
    required this.key,
    required this.type,
    required this.label,
    this.value,
    required this.source,
    this.locked = false,
    this.lockedReason,
    this.lockedBy = const <String>[],
    this.derived = false,
    this.apply,
    this.description,
    this.order,
    this.isSet = false,
    this.valid = true,
    this.options = const <SettingsFieldOption>[],
    this.problems = const <String>[],
    this.legacy = false,
    this.visible = true,
    this.required = false,
    this.lastChangedAt,
    this.deprecated = false,
    this.replacedBy,
    this.sunsetAt,
  });

  factory ResolvedSettingsField.fromMap(
    Map<String, dynamic> map, {
    Map<String, dynamic>? values,
    Map<String, dynamic>? sources,
  }) {
    final key = _asString(map['key'], fallback: '');
    final source = _asString(
      map['source'] ?? sources?[key],
      fallback: 'unknown',
    );
    return ResolvedSettingsField(
      key: key,
      type: _asString(map['type'], fallback: 'string'),
      label: _asString(map['label'], fallback: key),
      value: map.containsKey('value') ? map['value'] : values?[key],
      source: source,
      locked: _asBool(map['locked'], fallback: false),
      lockedReason: map['locked_reason'] is String
          ? map['locked_reason'] as String
          : null,
      lockedBy: _parseLockLayers(map['locked_by']),
      derived: _asBool(map['derived'], fallback: false) || source == 'derived',
      apply: map['apply'] is String ? map['apply'] as String : null,
      description:
          map['description'] is String ? map['description'] as String : null,
      order: _asOrder(map['order']),
      isSet: _asBool(map['is_set'], fallback: false),
      valid: _asBool(map['valid'], fallback: true),
      options: _parseOptions(map['options']),
      problems: _parseProblems(map['problems'] ?? map['warnings']),
      legacy: _asBool(map['legacy'], fallback: false),
      visible: _asBool(map['visible'], fallback: true),
      required: _asBool(map['required'], fallback: false),
      // Prefer the resolved-field key from §7.1; §11's `updated_at` wording is
      // accepted as a fallback. A non-string value is ignored rather than
      // coerced into a fabricated date.
      lastChangedAt: (map['last_changed_at'] ?? map['updated_at']) is String
          ? (map['last_changed_at'] ?? map['updated_at']) as String
          : null,
      deprecated: _asBool(map['deprecated'], fallback: false),
      replacedBy: map['replaced_by'] is String
          ? map['replaced_by'] as String
          : null,
      sunsetAt:
          map['sunset_at'] is String ? map['sunset_at'] as String : null,
    );
  }

  /// Honest, display-only rendering: no value is fabricated. Booleans become
  /// On/Off and a missing value becomes a dash. A secret's value is never
  /// returned by the backend, so its set/unset state comes solely from
  /// `is_set`: a set secret reads as "Set" instead of being mislabelled
  /// "Not set" just because the value is null.
  String get displayValue {
    final current = value;
    if (type == 'secret') return isSet ? tr('Set') : tr('Not set');
    if (current == null) return '-';
    // An `enum` field carries backend-declared `{value,label}` options
    // (CAPABILITY_PLUGIN_API.md §5.1). The editable dropdown uses those labels,
    // but a read-only enum — a derived value or any app-contributed value — used
    // to fall through to the raw token, hiding the human-readable name the
    // backend supplied. Reuse the declared option for the current value so the
    // effective value stays explainable (VISION "Effective settings are
    // explainable"). A value outside the declared options keeps its raw text:
    // never fabricate a label the backend did not declare (unknown-safe, §2
    // rule 3).
    if (type == 'enum') {
      final option = optionForValue();
      if (option != null) return option.label;
    }
    if (current is bool) return current ? tr('On') : tr('Off');
    if (current is List) return current.join(', ');
    return current.toString();
  }

  /// Whether the host understands this field's declared type. An unknown type
  /// must be rendered read-only with an unsupported badge, never silently
  /// coerced to a string (CAPABILITY_PLUGIN_API.md §2 rule 3 and §5.1).
  bool get isSupportedType => hostSupportedFieldTypes.contains(type);

  /// The declared option matching the current value, or null when the value is
  /// not one of the backend's choices. An enum editor may only be seeded from
  /// a declared option; otherwise it would present a choice the backend did
  /// not declare (CAPABILITY_PLUGIN_API.md §16).
  SettingsFieldOption? optionForValue() {
    final current = value?.toString();
    for (final option in options) {
      if (option.valueText == current) return option;
    }
    return null;
  }
}

/// A declared section of the composed agent-settings surface.
class SettingsSection {
  final String id;
  final SettingsScope scope;

  /// The scope string exactly as the backend declared it. For an unsupported
  /// scope this is the only honest explanation the view can echo: a newer
  /// backend contribution must never be silently renamed to `core` or `app`.
  /// Older schemas that omit `scope` fall back to the canonical `core`.
  final String declaredScope;
  final String label;
  final String? appId;
  final String state;
  final List<ResolvedSettingsField> fields;

  const SettingsSection({
    required this.id,
    required this.scope,
    required this.label,
    required this.state,
    required this.fields,
    this.appId,
    this.declaredScope = 'core',
  });

  bool get isAppSection => scope == SettingsScope.app;

  /// Core sections always apply. An app section applies only while its app is
  /// enabled. An unsupported scope never applies: this client does not
  /// understand it, so showing its values as in effect would be a lie.
  bool get isActive => switch (scope) {
        SettingsScope.core => true,
        SettingsScope.app => state == 'enabled',
        SettingsScope.unsupported => false,
      };

  /// Why an inactive app section does not apply, from the backend's declared
  /// lifecycle state (CAPABILITY_PLUGIN_API.md §6.1). A generic "inactive" tag
  /// cannot answer the user's question of *why* the values are not in effect —
  /// VISION requires that a disabled/blocked surface states its reason.
  ///
  /// Known states get a short, state-driven explanation; an unrecognised state
  /// is shown verbatim so a newer backend contribution is never silently
  /// relabelled (unknown-safe, CAPABILITY_PLUGIN_API.md §2 rule 3). Core and
  /// active sections have nothing to explain and return an empty string.
  String get inactiveExplanation {
    if (isActive) return '';
    return switch (state) {
      'disabled' => tr('disabled — excluded from the agent context'),
      'needs_configuration' => tr('needs configuration — settings must be valid first'),
      'unavailable' => tr('unavailable — source missing or incompatible'),
      'updating' => tr('updating — manifest reconciling'),
      'quarantined' => tr('quarantined — not executable'),
      'error' => tr('error — not executable'),
      _ => tr('inactive: {0}', [state]),
    };
  }

  factory SettingsSection.fromMap(
    Map<String, dynamic> map, {
    Map<String, dynamic>? values,
    Map<String, dynamic>? sources,
  }) {
    // A declared scope this host does not understand is kept as `unsupported`
    // with its raw string, rather than falling through to `core`. Only an
    // absent/invalid scope uses the legacy `core` default, so older schemas are
    // unaffected (CAPABILITY_PLUGIN_API.md §2 rule 3, §7.3).
    final rawScope = map['scope'];
    final SettingsScope scope;
    final String declaredScope;
    if (rawScope == 'core') {
      scope = SettingsScope.core;
      declaredScope = 'core';
    } else if (rawScope == 'app') {
      scope = SettingsScope.app;
      declaredScope = 'app';
    } else if (rawScope is String && rawScope.isNotEmpty) {
      scope = SettingsScope.unsupported;
      declaredScope = rawScope;
    } else {
      scope = SettingsScope.core;
      declaredScope = 'core';
    }
    final rawFields = map['fields'];
    final fields = <ResolvedSettingsField>[];
    if (rawFields is List) {
      for (final entry in rawFields) {
        if (entry is Map<String, dynamic>) {
          fields.add(ResolvedSettingsField.fromMap(
            entry,
            values: values,
            sources: sources,
          ));
        }
      }
    }
    return SettingsSection(
      id: _asString(map['id'], fallback: ''),
      scope: scope,
      declaredScope: declaredScope,
      label: _asString(map['label'], fallback: _asString(map['id'], fallback: '')),
      appId: map['app_id'] is String ? map['app_id'] as String : null,
      state: _asString(map['state'], fallback: 'enabled'),
      fields: fields,
    );
  }
}

/// Root of the declared agent-settings schema map.
class AgentSettingsSchema {
  final int revision;
  final List<SettingsSection> sections;

  /// Values the backend still holds for keys the current schema no longer
  /// declares (`unknown_fields` on `GET /agents/{id}/settings`). They belong to
  /// no section — a field absent from the schema cannot be grouped by it — so
  /// they are carried separately and rendered as read-only legacy values
  /// instead of being silently dropped (ACHIEVING_VISION.md §11).
  final List<ResolvedSettingsField> preservedFields;

  const AgentSettingsSchema({
    required this.revision,
    required this.sections,
    this.preservedFields = const <ResolvedSettingsField>[],
  });

  factory AgentSettingsSchema.fromMap(
    Map<String, dynamic> map, {
    Map<String, dynamic>? values,
    Map<String, dynamic>? sources,
  }) {
    // `GET /agents/{id}/settings` returns `values`/`sources` beside the schema;
    // a caller may also split them out explicitly. Both shapes must preserve
    // the same values, including those of unknown/legacy keys.
    final resolvedValues = values ?? (map['values'] is Map<String, dynamic>
        ? map['values'] as Map<String, dynamic>
        : null);
    final resolvedSources = sources ?? (map['sources'] is Map<String, dynamic>
        ? map['sources'] as Map<String, dynamic>
        : null);

    final rawSections = map['sections'];
    final sections = <SettingsSection>[];
    if (rawSections is List) {
      for (final entry in rawSections) {
        if (entry is Map<String, dynamic>) {
          sections.add(SettingsSection.fromMap(
            entry,
            values: resolvedValues,
            sources: resolvedSources,
          ));
        }
      }
    }

    final preserved = <ResolvedSettingsField>[];
    final rawUnknown = map['unknown_fields'];
    if (rawUnknown is List) {
      for (final entry in rawUnknown) {
        if (entry is! String || entry.isEmpty) continue;
        preserved.add(ResolvedSettingsField(
          key: entry,
          // A key without a declaration has no trusted type. Rendering it as
          // raw data (never an editor) is the only honest option.
          type: 'unknown',
          label: entry,
          value: resolvedValues?[entry],
          source: resolvedSources?[entry] ?? 'unknown',
          legacy: true,
        ));
      }
    }

    return AgentSettingsSchema(
      revision: _asInt(map['agent_revision'] ?? map['revision'], fallback: 0),
      sections: sections,
      preservedFields: List<ResolvedSettingsField>.unmodifiable(preserved),
    );
  }
}
