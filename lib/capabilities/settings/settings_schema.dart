// The headless core of the dynamic capability settings form.
//
// Everything here is plain Dart (plus ChangeNotifier for cheap rebuilds) so it
// can be unit-tested without pumping a widget. The renderer in
// dynamic_settings_form.dart only reads these types; it never invents defaults,
// validation rules or app-specific behaviour.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';

/// When a saved value takes effect. Mirrors the capability plugin contract:
/// `immediate`, `next_turn`, `restart`, `enable`, `never`.
enum SettingsApplyTiming { immediate, nextTurn, restart, enable, never, unknown }

SettingsApplyTiming parseApplyTiming(dynamic raw) {
  switch (_coerceString(raw, '').replaceAll('-', '_').toLowerCase()) {
    case 'immediate':
      return SettingsApplyTiming.immediate;
    case 'next_turn':
      return SettingsApplyTiming.nextTurn;
    case 'restart':
      return SettingsApplyTiming.restart;
    case 'enable':
      return SettingsApplyTiming.enable;
    case 'never':
      return SettingsApplyTiming.never;
    default:
      return SettingsApplyTiming.unknown;
  }
}

/// Short user-facing label for the apply badge. Hidden fields with an unknown
/// timing are still labelled honestly rather than silently treated as immediate.
String applyTimingLabel(SettingsApplyTiming timing) {
  switch (timing) {
    case SettingsApplyTiming.immediate:
      return tr('Applies immediately');
    case SettingsApplyTiming.nextTurn:
      return tr('Applies next turn');
    case SettingsApplyTiming.restart:
      return tr('Restart required');
    case SettingsApplyTiming.enable:
      return tr('Applied when enabled');
    case SettingsApplyTiming.never:
      return tr('Read-only');
    case SettingsApplyTiming.unknown:
      return tr('Timing unknown');
  }
}

/// The field types the host can render. `unknown` is kept explicit so newer
/// descriptors degrade to a read-only JSON view instead of crashing.
enum SettingsFieldType {
  string,
  integer,
  number,
  boolean,
  enumType,
  password,
  secret,
  list,
  array,
  object,
  path,
  directory,
  hostList,
  stringList,
  duration,
  json,
  unknown;

  static SettingsFieldType parse(dynamic raw) {
    final normalized =
        _coerceString(raw, 'string').replaceAll('-', '_').toLowerCase();
    switch (normalized) {
      case 'string':
        return SettingsFieldType.string;
      case 'integer':
      case 'int':
        return SettingsFieldType.integer;
      case 'number':
      case 'float':
        return SettingsFieldType.number;
      case 'boolean':
      case 'bool':
        return SettingsFieldType.boolean;
      case 'enum':
        return SettingsFieldType.enumType;
      case 'password':
        return SettingsFieldType.password;
      case 'secret':
        return SettingsFieldType.secret;
      case 'list':
        return SettingsFieldType.list;
      case 'array':
        return SettingsFieldType.array;
      case 'object':
      case 'dict':
        return SettingsFieldType.object;
      case 'path':
        return SettingsFieldType.path;
      case 'directory':
        return SettingsFieldType.directory;
      case 'host_list':
        return SettingsFieldType.hostList;
      case 'string_list':
        return SettingsFieldType.stringList;
      case 'duration':
        return SettingsFieldType.duration;
      case 'json':
        return SettingsFieldType.json;
      default:
        return SettingsFieldType.unknown;
    }
  }
}

/// One choice of an `enum` field. Descriptors may supply `options` as
/// `[{value, label}]`; v1 manifests supply a plain `enum` list of strings.
class SettingsEnumOption {
  final Object? value;
  final String label;

  const SettingsEnumOption(this.value, this.label);
}

/// A resolved field spec, normalised from descriptor JSON. Every reader is
/// defensive: GET /apps/{id}/config-schema and cached manifests echo unvalidated
/// JSON, so a scalar where a list/string was expected must degrade, not throw.
class SettingsFieldSpec {
  final String key;
  final SettingsFieldType type;
  final String label;
  final String description;
  final bool required;
  final Object? defaultValue;
  final String? group;
  final int? order;
  final bool advanced;
  final SettingsApplyTiming apply;
  final bool secret;
  final List<SettingsEnumOption> options;
  final num? min;
  final num? max;
  final int? minLength;
  final int? maxLength;
  final int? minItems;
  final int? maxItems;
  final String? pattern;

  /// Increment a numeric value must sit on. A `num` (not an `int`) because a
  /// `number` descriptor may declare a fractional step such as `0.25`.
  final num? step;

  /// Maximum number of decimal places a `number` value may carry.
  final int? decimals;
  final bool multiline;
  final SettingsCondition? visibleWhen;
  final SettingsCondition? requiredWhen;
  final SettingsCondition? enabledWhen;
  final bool locked;
  final String? lockedReason;

  /// Policy layer names that locked this field (`locked_by` in the v2 field
  /// descriptor, CAPABILITY_PLUGIN_API.md §5). A non-empty list is a declared
  /// policy lock: the client must not edit the field or write it back, even if
  /// a resolved read has not echoed its `locked` flag yet. Safety policy may
  /// tighten a value but must never be silently loosened by the client.
  final List<String> lockedBy;
  final bool deprecated;

  /// The key the descriptor says replaces this one (`replaced_by` in §5 and §12
  /// of the capability plugin contract). Carried verbatim and never used to
  /// rewrite or drop the stored value: deprecation is backend-declared state
  /// about a still-effective field, and only the backend decides when it stops
  /// applying. A malformed (non-string) declaration is ignored rather than
  /// turned into a fabricated replacement key.
  final String? replacedBy;

  const SettingsFieldSpec({
    required this.key,
    required this.type,
    this.label = '',
    this.description = '',
    this.required = false,
    this.defaultValue,
    this.group,
    this.order,
    this.advanced = false,
    this.apply = SettingsApplyTiming.unknown,
    this.secret = false,
    this.options = const [],
    this.min,
    this.max,
    this.minLength,
    this.maxLength,
    this.minItems,
    this.maxItems,
    this.pattern,
    this.step,
    this.decimals,
    this.multiline = false,
    this.visibleWhen,
    this.requiredWhen,
    this.enabledWhen,
    this.locked = false,
    this.lockedReason,
    this.lockedBy = const [],
    this.deprecated = false,
    this.replacedBy,
  });

  factory SettingsFieldSpec.fromJson(dynamic raw) {
    final map = _stringKeyedMap(raw);
    // v2 descriptors use `key`; v1 config_schema uses `name`.
    final key = _coerceString(map['key'], '');
    final resolvedKey = key.isEmpty ? _coerceString(map['name'], '') : key;
    final type = SettingsFieldType.parse(map['type']);
    // A write-only field is known from three declarations (v1 `password`, v2
    // `secret`, or a `secret: true` flag on any type). An unvalidated manifest
    // can echo a plaintext `default` for it; dropping it at this boundary is
    // defence in depth alongside the controller, which never seeds a secret
    // from a backend value. The canonical FieldSchema applies the same rule, so
    // a renderer inspecting a spec must never find a credential in it.
    final secret = _coerceBool(map['secret']) ||
        type == SettingsFieldType.secret ||
        type == SettingsFieldType.password;
    return SettingsFieldSpec(
      key: resolvedKey,
      type: type,
      label: _coerceString(map['label'], resolvedKey),
      description: _coerceString(map['description'], ''),
      required: _coerceBool(map['required']),
      defaultValue: secret ? null : map['default'],
      group: map['group'] is String ? map['group'] as String : null,
      order: _coerceInt(map['order']),
      advanced: _coerceBool(map['advanced']),
      apply: parseApplyTiming(map['apply']),
      secret: secret,
      options: _parseOptions(map),
      min: _coerceDouble(map['min']),
      max: _coerceDouble(map['max']),
      minLength: _coerceInt(map['min_length']),
      maxLength: _coerceInt(map['max_length']),
      minItems: _coerceInt(map['min_items']),
      maxItems: _coerceInt(map['max_items']),
      pattern: map['pattern'] is String ? map['pattern'] as String : null,
      step: _coerceDouble(map['step']),
      decimals: _coerceInt(map['decimals']),
      multiline: _coerceBool(map['multiline']),
      visibleWhen: SettingsCondition.fromField(map['visible_when']),
      requiredWhen: SettingsCondition.fromField(map['required_when']),
      enabledWhen: SettingsCondition.fromField(map['enabled_when']),
      locked: _coerceBool(map['locked']),
      lockedReason: map['locked_reason'] is String
          ? map['locked_reason'] as String
          : null,
      lockedBy: _lockLayers(map['locked_by']),
      deprecated: _coerceBool(map['deprecated']),
      replacedBy: map['replaced_by'] is String
          ? map['replaced_by'] as String
          : null,
    );
  }

  /// Password fields in today's manifests and `secret` fields in the v2
  /// descriptor share the write-only, masked rendering path.
  bool get isSecret =>
      secret ||
      type == SettingsFieldType.secret ||
      type == SettingsFieldType.password;

  /// Types whose value is a real JSON list/map rather than a scalar.
  bool get isStructured =>
      type == SettingsFieldType.list ||
      type == SettingsFieldType.array ||
      type == SettingsFieldType.object;

  /// Comma-separated list-of-strings types.
  bool get isStringList =>
      type == SettingsFieldType.hostList ||
      type == SettingsFieldType.stringList;

  bool get isNumeric =>
      type == SettingsFieldType.integer ||
      type == SettingsFieldType.number ||
      type == SettingsFieldType.duration;

  /// A descriptor contribution this host cannot render faithfully. Either the
  /// type itself is unknown, or it is an `enum` with no declared choices: a
  /// dropdown needs options, and a free-text box would let the client write an
  /// unconstrained value into a field the backend declared as a constrained
  /// choice (silently coercing an enum to a string, or failing the atomic save).
  /// Both degrade to read-only JSON with an unsupported badge — never edited,
  /// never written back — because the client cannot safely re-serialise a value
  /// it cannot interpret.
  bool get isUnsupported => type == SettingsFieldType.unknown ||
      (type == SettingsFieldType.enumType && options.isEmpty);

  bool get isReadOnly => apply == SettingsApplyTiming.never ||
      locked ||
      lockedBy.isNotEmpty ||
      isUnsupported;

  /// `locked_by` names the backend layers that locked a value. Only non-empty
  /// strings count as declared layers: a scalar or a malformed list entry is
  /// not a policy declaration and must never become a fabricated reason to
  /// lock (or unlock) a field. Mirrors the agent-settings schema's parser so
  /// both settings surfaces read the same descriptor key the same way.
  static List<String> _lockLayers(dynamic raw) {
    if (raw is! List) return const [];
    final layers = <String>[];
    for (final entry in raw) {
      if (entry is String && entry.isNotEmpty) layers.add(entry);
    }
    return List<String>.unmodifiable(layers);
  }

  static List<SettingsEnumOption> _parseOptions(Map<String, dynamic> map) {
    final raw = map['options'];
    // v2 descriptors normally send `{value, label}` objects, but the same
    // unvalidated wire that can echo a scalar where a list was expected can
    // also send a plain `options: ["basic", "extended"]` list (the v1 `enum`
    // spelling), or a single bare option. Dropping those entries would leave
    // the field with no options, so the renderer would fall back to a free-text
    // box and write an unconstrained value into an enum field. Treat every
    // non-null bare entry as its own value with its own text as the label,
    // preserving its declared JSON type (mirroring the canonical FieldSchema
    // parser). A `null` entry or an empty map is not a choice and is skipped.
    final entries = raw is List
        ? raw
        : (raw == null || raw is Map ? const <Object?>[] : [raw]);
    final options = <SettingsEnumOption>[];
    if (raw is Map) {
      options.addAll(_optionFromMap(_stringKeyedMap(raw)));
    }
    for (final entry in entries) {
      final entryMap = _stringKeyedMap(entry);
      if (entryMap.isNotEmpty) {
        options.addAll(_optionFromMap(entryMap));
      } else if (entry != null) {
        options.add(SettingsEnumOption(entry, entry.toString()));
      }
    }
    if (options.isNotEmpty) return options;
    // v1 manifests carry a plain `enum` list, which may itself be malformed.
    return _stringList(map['enum'])
        .map((value) => SettingsEnumOption(value, value))
        .toList();
  }

  static Iterable<SettingsEnumOption> _optionFromMap(
      Map<String, dynamic> entryMap) {
    if (!entryMap.containsKey('value')) return const <SettingsEnumOption>[];
    return [
      SettingsEnumOption(
        entryMap['value'],
        _coerceString(entryMap['label'], _coerceString(entryMap['value'], '')),
      ),
    ];
  }
}

/// Inputs available to a [SettingsCondition]. Conditions about backend state or
/// permissions are resolved by the backend; this evaluator only handles the
/// client-side fields and the flags the caller passes in.
class SettingsEvalContext {
  final Map<String, dynamic> values;
  final Set<String> states;
  final Set<String> permissions;

  const SettingsEvalContext({
    this.values = const {},
    this.states = const {},
    this.permissions = const {},
  });
}

/// A deliberately small condition evaluator for `visible_when` /
/// `required_when`.
///
/// Shapes:
///   {"field": "mode", "op": "in", "value": ["extended", "unrestricted"]}
///   {"state": "enabled"} / {"state": ["enabled", "disabled"]}
///   {"permission": "net.smtp"}
///   {"all": [ ... ]} / {"any": [ ... ]} / {"not": { ... }}
///
/// Ops: eq, neq/ne, in, not_in, exists, matches, gt, lt.
///
/// Rules that matter for safety: an empty or unrecognised condition evaluates to
/// **false** (never a silent `true`), a condition referencing a field not in the
/// context is false, and recursion is capped so a hostile descriptor cannot
/// blow the stack. The backend remains authoritative for policy; this evaluator
/// only drives show/hide and required hints until resolved flags are returned.
class SettingsCondition {
  final Map<String, dynamic> raw;

  const SettingsCondition(this.raw);

  factory SettingsCondition.fromJson(dynamic json) {
    final map = _stringKeyedMap(json);
    return map.isEmpty ? const SettingsCondition({}) : SettingsCondition(map);
  }

  static const int _maxDepth = 8;

  /// The operators this evaluator understands (including the accepted aliases
  /// used by [_applyOp]). Anything else is a newer descriptor the host cannot
  /// explain, so it must not influence visibility or requiredness.
  static const Set<String> _knownOps = {
    'eq', 'neq', 'ne', 'in', 'not_in', 'notin', 'exists', 'matches', 'gt', 'lt',
  };

  /// An absent/malformed condition means "no condition", not an empty one that
  /// would evaluate to false and hide the field permanently.
  static SettingsCondition? fromField(dynamic raw) =>
      raw is Map ? SettingsCondition.fromJson(raw) : null;

  bool evaluate(SettingsEvalContext context, [int depth = 0]) {
    if (depth > _maxDepth || raw.isEmpty) return false;
    // `not` inverts its child. Without this pre-flight check an unknown field
    // reference or operator (which [_applyOp] reports as false) would be
    // inverted into a silent `true` and reveal or require a field the backend
    // never resolved — the exact failure the condition contract forbids.
    // Only a whole tree we can explain is allowed to drive the form.
    if (!_isEvaluable(raw, context)) return false;

    final all = raw['all'];
    if (all is List) {
      if (all.isEmpty) return false;
      return all.every(
        (c) => SettingsCondition.fromJson(c).evaluate(context, depth + 1),
      );
    }
    final any = raw['any'];
    if (any is List) {
      if (any.isEmpty) return false;
      return any.any(
        (c) => SettingsCondition.fromJson(c).evaluate(context, depth + 1),
      );
    }
    if (raw.containsKey('not')) {
      return !SettingsCondition.fromJson(raw['not']).evaluate(context, depth + 1);
    }
    if (raw.containsKey('state')) {
      final value = raw['state'];
      if (value is List) {
        return value.any((s) => context.states.contains(s.toString()));
      }
      return context.states.contains(value.toString());
    }
    if (raw.containsKey('permission')) {
      return context.permissions.contains(raw['permission'].toString());
    }
    if (raw.containsKey('field')) {
      final key = raw['field'].toString();
      // Unknown field references are descriptor errors, never silent true.
      if (!context.values.containsKey(key)) return false;
      return _applyOp(
        _coerceString(raw['op'], '').toLowerCase(),
        context.values[key],
        raw['value'],
      );
    }
    return false;
  }

  /// Whether every branch of [node] is something this evaluator can explain:
  /// a state/permission check, or a known operator with a decidable operand
  /// against a field present in [context]. Compound nodes recurse with the same
  /// depth cap as [evaluate].
  ///
  /// "Explainable" means "decidable", not just "recognised": a known operator
  /// whose operand is malformed (a scalar for `in`, an unparseable regex for
  /// `matches`, text for `gt`/`lt`) makes [_applyOp] return its plain `false`
  /// fallback. That is the same non-answer as an unknown field or op, so it
  /// must be just as non-invertible — see [_operandIsDecidable].
  ///
  /// This is deliberately separate from evaluation so `not` cannot turn an
  /// unknown leaf's `false` into a `true` that silently shows a field. Every
  /// branch of `any` must be explainable too: a tree like
  /// `not: {any: [unknown field, state: disabled]}` evaluates its `any` to
  /// false, and inverting that would reveal a field from a condition this host
  /// cannot explain. Accepting one explainable branch was only safe while the
  /// result could not be flipped by an unknown one — under `not` (or `not`
  /// twice) it can, so the whole tree must be understood before it may drive
  /// visibility or requiredness. A genuinely unexplainable descriptor stays
  /// hidden instead of being silently promoted by a fallback evaluator.
  static bool _isEvaluable(Object? node, SettingsEvalContext context,
      [int depth = 0]) {
    if (depth > _maxDepth || node is! Map) return false;
    final map = _stringKeyedMap(node);
    if (map.isEmpty) return false;

    final all = map['all'];
    if (all is List) {
      return all.isNotEmpty &&
          all.every((c) => _isEvaluable(c, context, depth + 1));
    }
    final any = map['any'];
    if (any is List) {
      return any.isNotEmpty &&
          any.every((c) => _isEvaluable(c, context, depth + 1));
    }
    if (map.containsKey('not')) {
      return _isEvaluable(map['not'], context, depth + 1);
    }
    if (map.containsKey('state') || map.containsKey('permission')) return true;
    if (map.containsKey('field')) {
      final key = map['field'].toString();
      if (!context.values.containsKey(key)) return false;
      final op = _coerceString(map['op'], '').toLowerCase();
      return _knownOps.contains(op) &&
          _operandIsDecidable(op, context.values[key], map['value']);
    }
    return false;
  }

  /// Whether [_applyOp] can genuinely decide this leaf rather than falling
  /// through to its "cannot interpret" `false`. The wire is unvalidated: a v1
  /// manifest or a cached descriptor can send a scalar where `in` expects a
  /// list, a malformed regex, or text where `gt` expects a number. Each of
  /// those makes [_applyOp] return false for a reason other than "the
  /// comparison was false". Under `not` (including double negation and a
  /// compound tree) that fallback would flip to a silent `true`, revealing or
  /// requiring a field the backend never resolved — exactly the failure the
  /// evaluator's pre-flight exists to prevent. A leaf that cannot be decided
  /// stays unexplainable, so the whole condition stays false.
  ///
  /// This mirrors [_applyOp] rather than duplicating its comparisons: only the
  /// operand shapes that make a real decision are accepted here.
  static bool _operandIsDecidable(String op, Object? actual, Object? expected) {
    switch (op) {
      case 'in':
      case 'not_in':
      case 'notin':
        return expected is List;
      case 'matches':
        if (expected == null) return false;
        try {
          RegExp(expected.toString());
          return true;
        } catch (_) {
          return false; // malformed pattern never decides a condition
        }
      case 'gt':
      case 'lt':
        return _compare(actual, expected) != null;
      default:
        // eq/neq/ne and exists always reach a real boolean via _valuesEqual.
        // Guard the equality too: a non-JSON-serialisable map would otherwise
        // throw inside jsonEncode instead of degrading to an unknown leaf.
        try {
          _valuesEqual(actual, expected);
          return true;
        } catch (_) {
          return false;
        }
    }
  }

  static bool _applyOp(String op, Object? actual, Object? expected) {
    switch (op) {
      case 'eq':
        return _valuesEqual(actual, expected);
      case 'neq':
      case 'ne':
        return !_valuesEqual(actual, expected);
      case 'in':
        return expected is List &&
            expected.any((e) => _valuesEqual(actual, e));
      case 'not_in':
      case 'notin':
        return expected is List &&
            !expected.any((e) => _valuesEqual(actual, e));
      case 'exists':
        return actual != null;
      case 'matches':
        if (actual == null || expected == null) return false;
        try {
          return RegExp(expected.toString()).hasMatch(actual.toString());
        } catch (_) {
          return false; // malformed pattern never throws or matches
        }
      case 'gt':
        final cmp = _compare(actual, expected);
        return cmp != null && cmp > 0;
      case 'lt':
        final cmp = _compare(actual, expected);
        return cmp != null && cmp < 0;
      default:
        return false;
    }
  }

  static num? _compare(Object? a, Object? b) {
    final left = a is num ? a : num.tryParse(a.toString());
    final right = b is num ? b : num.tryParse(b.toString());
    if (left == null || right == null) return null;
    return left.toDouble() - right.toDouble();
  }
}

/// Converts between the text a user types and the typed value the backend
/// expects. Mirrors apps_tab.dart's `_initialConfigText` / `_parseConfigValue`
/// defensiveness, extended for the descriptor field vocabulary.
class SettingsValueCodec {
  static String encode(SettingsFieldSpec spec, Object? value) {
    if (value == null) return '';
    // JSON manifests commonly serialise an integer like `20.0`. Calling encode
    // on it must not produce `20.0`: decode would reject its own output and the
    // field could never be saved. Normalise whole numbers to integer text.
    if (spec.type == SettingsFieldType.integer) {
      final whole = _wholeInt(value);
      if (whole != null) return whole.toString();
    }
    // `json` fields carry either pre-serialised text or a structured default.
    // Encoding a map/list with Dart's toString() yields `{a: 1}` — not JSON —
    // so the field would fail its own validator and block every save. Keep text
    // untouched and serialise structured values exactly like the other JSON
    // field types, so encode/decode/validate agree on a round-trip.
    if (spec.isStructured || spec.type == SettingsFieldType.json) {
      return value is String ? value : jsonEncode(value);
    }
    if (spec.isStringList && value is Iterable) {
      return value.map((e) => e.toString()).join(', ');
    }
    return value.toString();
  }

  static ({Object? value, String? error}) decode(
      SettingsFieldSpec spec, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      // An emptied structured editor means "no items", not "clear the field".
      // The settings PUT reads an explicit null as a clear and only allows that
      // for nullable or secret fields (CAPABILITY_PLUGIN_API.md §7.2); the old
      // config dialog sent [] / {} for exactly this case. Returning null here
      // also short-circuits min_items validation, so a list that must hold at
      // least one item could be emptied and saved without an inline error.
      // Scalar and json fields keep the unchanged/null semantics they have.
      switch (spec.type) {
        case SettingsFieldType.list:
        case SettingsFieldType.array:
          return (value: <dynamic>[], error: null);
        case SettingsFieldType.object:
          return (value: <String, dynamic>{}, error: null);
        case SettingsFieldType.hostList:
        case SettingsFieldType.stringList:
          return (value: <String>[], error: null);
        default:
          return (value: null, error: null);
      }
    }
    switch (spec.type) {
      case SettingsFieldType.integer:
        // Accept both `20` and JSON's `20.0` when it is a whole number; a
        // fractional value is still an error, never silently truncated.
        final value = int.tryParse(trimmed) ?? _wholeInt(double.tryParse(trimmed));
        return value == null
            ? (value: null, error: tr('Enter a whole number'))
            : (value: value, error: null);
      case SettingsFieldType.number:
      case SettingsFieldType.duration:
        final value = double.tryParse(trimmed);
        // `double.tryParse` accepts `Infinity`, `NaN` and overflow such as
        // `1e999`. None of those is a usable setting value: `jsonEncode`
        // throws on them, so a submit would crash in the typed service before
        // the backend ever saw a request. Treat them as parse errors, the same
        // way the integer branch rejects non-finite values via `_wholeInt`.
        if (value == null || !value.isFinite) {
          return (value: null, error: tr('Enter a number'));
        }
        return (value: value, error: null);
      case SettingsFieldType.boolean:
        // A checkbox is not text-edited by the renderer, but callers may feed
        // text in. Normalise here too so decode/validate/setText agree with
        // the typed state the controller holds.
        return (value: _coerceBool(trimmed), error: null);
      case SettingsFieldType.list:
      case SettingsFieldType.array:
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is List) return (value: decoded, error: null);
        } catch (_) {}
        return (
          value: null,
          error: tr('Enter a JSON list, e.g. ["a", "b"]')
        );
      case SettingsFieldType.object:
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) return (value: decoded, error: null);
        } catch (_) {}
        return (
          value: null,
          error: tr('Enter a JSON object, e.g. {"key": "value"}')
        );
      case SettingsFieldType.json:
        try {
          jsonDecode(trimmed);
          return (value: text, error: null); // keep the user's exact text
        } catch (_) {
          return (value: null, error: tr('Invalid JSON'));
        }
      case SettingsFieldType.hostList:
      case SettingsFieldType.stringList:
        final items = trimmed
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        return (value: items, error: null);
      default:
        // Strings keep the untrimmed text; only validation trims.
        return (value: text, error: null);
    }
  }
}

/// Client-side validation. Server validation is authoritative, but these checks
/// keep obviously bad input from being persisted (the same defensiveness the
/// monolithic dialog had). Validation is all-or-nothing at the form level.
class SettingsValidator {
  /// [required] overrides [spec.required] so a `required_when` condition is
  /// enforced at validation time, not just displayed as an asterisk.
  static String? validate(SettingsFieldSpec spec, Object? value,
      {bool? required}) {
    final requiredFlag = required ?? spec.required;
    // Empty collections are still checked against min_items; only null and
    // blank strings short-circuit as "absent".
    if (value == null || (value is String && value.trim().isEmpty)) {
      return requiredFlag ? tr('Required') : null;
    }

    switch (spec.type) {
      case SettingsFieldType.integer:
        // A whole-number double is still an integer value; a fractional one is
        // not. Keep the typed result an int (the codec normalises text input).
        if (_wholeInt(value) == null) return tr('Enter a whole number');
        break;
      case SettingsFieldType.number:
      case SettingsFieldType.duration:
        // A programmatic value (merged resolved read, cached config) can reach
        // the validator without passing through the text codec. Guard here too
        // so an unsendable double cannot enter a snapshot or a payload.
        if (value is! num || !value.isFinite) return tr('Enter a number');
        break;
      case SettingsFieldType.boolean:
        if (value is! bool) return tr('Expected a checkbox value');
        break;
      case SettingsFieldType.enumType:
        if (spec.options.isNotEmpty &&
            !spec.options.any((o) => _valuesEqual(o.value, value))) {
          return tr('Choose a valid option');
        }
        break;
      case SettingsFieldType.list:
      case SettingsFieldType.array:
        if (value is! List) return tr('Enter a JSON list');
        break;
      case SettingsFieldType.object:
        if (value is! Map) return tr('Enter a JSON object');
        break;
      case SettingsFieldType.json:
        if (value is! String) return tr('Enter JSON');
        try {
          jsonDecode(value);
        } catch (_) {
          return tr('Invalid JSON');
        }
        break;
      default:
        break;
    }

    if (value is num) {
      if (spec.type == SettingsFieldType.duration && value < 0) {
        return tr('Duration cannot be negative');
      }
      if (spec.min != null && value < spec.min!) {
        return tr('Must be at least {0}', [_formatNum(spec.min!)]);
      }
      if (spec.max != null && value > spec.max!) {
        return tr('Must be at most {0}', [_formatNum(spec.max!)]);
      }
      // CAPABILITY_PLUGIN_API.md §5.1 declares `step` for integer/number and
      // `decimals` for number. Enforce them with the same defensiveness as
      // min/max: the backend stays authoritative, but an obviously off-grid
      // value must not be persisted. A malformed declaration (zero, negative
      // or non-finite step; out-of-range decimals) is ignored rather than
      // becoming a fabricated constraint that blocks every save.
      if ((spec.type == SettingsFieldType.integer ||
              spec.type == SettingsFieldType.number) &&
          spec.step != null &&
          spec.step!.isFinite &&
          spec.step! > 0) {
        // Steps are anchored at min when one is declared, matching the
        // number-input convention: min=1/step=5 allows 1, 6, 11... not 5.
        final base = spec.min != null && spec.min!.isFinite ? spec.min! : 0;
        if (!_isOnStep(value, spec.step!, base)) {
          return base == 0
              ? tr('Must be a multiple of {0}', [_formatNum(spec.step!)])
              : tr('Must start at {0} and increase in steps of {1}', [_formatNum(base), _formatNum(spec.step!)]);
        }
      }
      if (spec.type == SettingsFieldType.number &&
          spec.decimals != null &&
          spec.decimals! >= 0 &&
          spec.decimals! <= _maxConstrainedDecimals &&
          _exceedsDecimals(value, spec.decimals!)) {
        return tr('Use at most {0} decimal places', [spec.decimals]);
      }
    }

    if (value is String) {
      if (spec.minLength != null && value.length < spec.minLength!) {
        return tr('Must be at least {0} characters', [spec.minLength]);
      }
      if (spec.maxLength != null && value.length > spec.maxLength!) {
        return tr('Must be at most {0} characters', [spec.maxLength]);
      }
      if (spec.pattern != null && spec.pattern!.isNotEmpty) {
        try {
          if (!RegExp(spec.pattern!).hasMatch(value)) return tr('Invalid format');
        } catch (_) {
          // A malformed descriptor pattern is ignored, never crashes the form.
        }
      }
    }

    final length = value is List ? value.length : null;
    if (length != null) {
      if (spec.minItems != null && length < spec.minItems!) {
        return tr('Select at least {0} items', [spec.minItems]);
      }
      if (spec.maxItems != null && length > spec.maxItems!) {
        return tr('Select at most {0} items', [spec.maxItems]);
      }
    }

    return null;
  }
}

/// One field entry from a resolved settings read (GET .../settings).
///
/// The backend is authoritative for these flags; the client never recomputes
/// policy. This model deliberately has **no `value` member**: resolved values
/// are supplied by the caller as `values`, and a secret's backend `value` must
/// never enter client state at all — only its `is_set` flag crosses the wire.
/// Flags the backend did not send stay `null` so the small local condition
/// evaluator can act as a fallback until resolved flags are available.
class SettingsResolvedField {
  final String key;
  final String? source;
  final bool? locked;
  final String? lockedReason;
  final bool? visible;
  final bool? required;
  final bool? valid;
  final SettingsApplyTiming? apply;
  final bool? isSet;

  /// When the backend last changed this value, carried verbatim from the
  /// resolved field (`last_changed_at` in CAPABILITY_PLUGIN_API.md §7.1,
  /// `updated_at` in ACHIEVING_VISION.md §11). A write-only secret never
  /// returns its value, so this timestamp plus `is_set` is the only honest way
  /// to answer "was it set, and when — including by another device?". It is
  /// backend-owned metadata: the client never invents, reformats or writes it
  /// back, so a schema that omits it stays unaffected.
  final String? lastChangedAt;

  /// Field-level reasons a stored value needs attention, taken verbatim from
  /// the backend's `problems` (or `warnings`) list. CAPABILITY_PLUGIN_API.md
  /// §7.1 sends the reason for `valid: false` here; dropping it would leave an
  /// invalid setting as a dead end with no explanation. This mirrors the agent
  /// settings resolved field so both settings surfaces read the same contract
  /// the same way.
  final List<String> problems;

  const SettingsResolvedField({
    required this.key,
    this.source,
    this.locked,
    this.lockedReason,
    this.visible,
    this.required,
    this.valid,
    this.apply,
    this.isSet,
    this.lastChangedAt,
    this.problems = const <String>[],
  });

  factory SettingsResolvedField.fromJson(dynamic raw) {
    final map = _stringKeyedMap(raw);
    return SettingsResolvedField(
      key: _coerceString(map['key'], _coerceString(map['name'], '')),
      source: map['source'] is String ? map['source'] as String : null,
      locked: map.containsKey('locked') ? _coerceBool(map['locked']) : null,
      lockedReason: map['locked_reason'] is String
          ? map['locked_reason'] as String
          : null,
      visible: map.containsKey('visible') ? _coerceBool(map['visible']) : null,
      required: map.containsKey('required') ? _coerceBool(map['required']) : null,
      valid: map.containsKey('valid') ? _coerceBool(map['valid']) : null,
      apply: map.containsKey('apply') ? parseApplyTiming(map['apply']) : null,
      isSet: map.containsKey('is_set') ? _coerceBool(map['is_set']) : null,
      // Prefer the resolved-field key from §7.1; §11's `updated_at` wording is
      // accepted as a fallback. A non-string value is ignored rather than
      // coerced into a fabricated date (mirrors the agent settings schema).
      lastChangedAt: (map['last_changed_at'] ?? map['updated_at']) is String
          ? (map['last_changed_at'] ?? map['updated_at']) as String
          : null,
      problems: _parseFieldProblems(map['problems'] ?? map['warnings']),
    );
  }
}

/// Human label for the scope that supplied a resolved value. An unknown source
/// is labelled honestly instead of being silently dropped.
String settingsSourceLabel(String? source) {
  switch (source) {
    case 'manifest_default':
      return tr('Manifest default');
    case 'global_policy':
      return tr('Global policy');
    case 'agent_override':
      return tr('Agent override');
    case 'runtime_override':
      return tr('Runtime override');
    case 'derived':
      return tr('Derived (read-only)');
    case null:
      return '';
    default:
      return tr('Unknown source ({0})', [source]);
  }
}

/// A rejected settings save that carries the backend's per-field reasons.
///
/// The settings PUT is atomic: a 422 writes nothing and returns
/// `detail.fields` as `{key, code, message}` entries. Transport/typed services
/// construct this exception; the form never parses raw HTTP and never invents
/// a field reason. Only keys and messages enter client state — never values,
/// so a rejected secret stays write-only (the error shape carries no values).
class SettingsSaveException implements Exception {
  final String message;
  final Map<String, String> fieldErrors;

  const SettingsSaveException(this.message, {this.fieldErrors = const {}});

  bool get hasFieldErrors => fieldErrors.isNotEmpty;

  /// Parse the documented error shape defensively. Unknown or malformed shapes
  /// degrade to a message-only exception: never a silent success and never a
  /// fabricated field reason. Multiple problems on one key are all kept, since
  /// an atomic rejection reports them together.
  factory SettingsSaveException.fromResponse(
    dynamic body, {
    String fallbackMessage = 'Settings were rejected',
  }) {
    final detail = _stringKeyedMap(body)['detail'];
    if (detail is String && detail.isNotEmpty) {
      return SettingsSaveException(detail);
    }
    final detailMap = _stringKeyedMap(detail);
    final errors = <String, String>{};
    final fields = detailMap['fields'];
    if (fields is List) {
      for (final raw in fields) {
        final field = _stringKeyedMap(raw);
        final key = _coerceString(field['key'], '');
        if (key.isEmpty) continue;
        final reason = _coerceString(
          field['message'],
          _coerceString(field['code'], ''),
        );
        if (reason.isEmpty) continue;
        errors[key] = errors.containsKey(key)
            ? '${errors[key]}; $reason'
            : reason;
      }
    }
    final code = _coerceString(detailMap['code'], '');
    final message = code.isEmpty ? tr(fallbackMessage) : '${tr(fallbackMessage)} ($code)';
    final Map<String, String> fieldErrors = Map.unmodifiable(errors);
    if (code == 'revision_conflict') {
      // A 409 carries no per-field reasons, but it does carry the revision the
      // write must be retried against and the names of the fields that changed.
      // Dropping them leaves the form stuck re-sending a stale expected_revision
      // forever. Only names cross this boundary — never values, even for secrets.
      return SettingsRevisionConflict(
        message,
        fieldErrors: fieldErrors,
        currentRevision: _coerceInt(detailMap['current_revision']),
        changedFields: _stringList(detailMap['changed_fields']),
      );
    }
    return SettingsSaveException(message, fieldErrors: fieldErrors);
  }

  @override
  String toString() => 'SettingsSaveException: $message';
}

/// A rejected write caused by a concurrent settings edit (HTTP 409).
///
/// The backend reports the revision the write should be retried against and the
/// names of the fields that changed meanwhile. Both are surfaced so the caller
/// can show a real conflict instead of silently retrying with a stale guard —
/// and so a retry can succeed without rebuilding the form and losing edits.
/// Field *names* only: a conflict never carries values, including secrets.
class SettingsRevisionConflict extends SettingsSaveException {
  /// The backend's `current_revision`, or null when the body omitted or mangled
  /// it. Never invented: a missing revision must not become a fabricated `0`
  /// that turns a conflict into an overwrite.
  final int? currentRevision;

  /// Names of fields changed by the concurrent edit. No values are present.
  final List<String> changedFields;

  const SettingsRevisionConflict(
    super.message, {
    super.fieldErrors,
    this.currentRevision,
    this.changedFields = const [],
  });

  bool get hasCurrentRevision => currentRevision != null;
}

enum _SecretEditKind { setValue, clear }

class _SecretEdit {
  final _SecretEditKind kind;
  final String? value;
  const _SecretEdit._(this.kind, this.value);
  factory _SecretEdit.setEdit(String value) =>
      _SecretEdit._(_SecretEditKind.setValue, value);
  static const clearEdit = _SecretEdit._(_SecretEditKind.clear, null);
}

/// The typed result of a form submission.
///
/// `values` holds all non-secret typed values (for inspection); `dirtyValues`
/// only the changed ones; `secretWrites` holds write-only secrets where a
/// `null` value means "clear" (matches the capability settings PUT contract).
/// [writableKeys] lists the keys the client is allowed to write — locked,
/// derived and never-apply fields are owned by the backend and must never be
/// echoed back. Consumers should send `toPayload()` to a typed service — never
/// an app-specific path.
class SettingsSnapshot {
  final Map<String, Object?> values;
  final Map<String, Object?> dirtyValues;
  final Map<String, Object?> secretWrites;
  final Set<String> dirtyKeys;
  final Set<String> writableKeys;

  /// The revision the typed values were read against. The settings PUT contract
  /// requires it as `expected_revision` so a concurrent edit is a 409 rather
  /// than a silent overwrite. Null means the read did not report one; the
  /// client never invents a revision.
  final int? expectedRevision;

  const SettingsSnapshot({
    required this.values,
    required this.dirtyValues,
    required this.secretWrites,
    required this.dirtyKeys,
    required this.writableKeys,
    this.expectedRevision,
  });

  bool get isDirty => dirtyKeys.isNotEmpty;

  /// A settings PUT reads an omitted key as "unchanged" and an explicit `null`
  /// as "clear". A backend-owned field is not in [writableKeys] (and a derived
  /// field has no local value at all), so echoing it back could clear a value
  /// the client does not own and make the whole atomic save fail.
  ///
  /// [expectedRevision] is a separate top-level member of the payload, never a
  /// field: it is omitted entirely when the read did not supply one, so the
  /// caller cannot mistake a fabricated `0` for a real revision.
  Map<String, dynamic> toPayload() => {
        if (expectedRevision != null) 'expected_revision': expectedRevision,
        'values': {
          for (final entry in values.entries)
            // Last line of defence: a non-finite double cannot be jsonEncoded,
            // and may have been merged in programmatically after validation.
            // Omitting a key means "unchanged", never the "clear" a null would
            // mean, so dropping it is the safe outcome.
            //
            // A null on a *clean* field is the same case: the client simply
            // never held a value for it (no default, no resolved value). The
            // settings PUT reads an omitted key as "unchanged" and an explicit
            // null as "clear" (CAPABILITY_PLUGIN_API.md §7.2), so echoing that
            // null back could erase a manifest default or a policy value the
            // client never received. Only a dirty null — the user erasing a
            // box that had a value — is an intentional clear and is sent.
            if (writableKeys.contains(entry.key) &&
                !_isUnsendable(entry.value) &&
                (entry.value != null || dirtyKeys.contains(entry.key)))
              entry.key: entry.value,
        },
        if (secretWrites.isNotEmpty) 'secrets': secretWrites,
      };
}

/// Owns the form's typed values, secret set/clear state, conditional evaluation
/// and dirty tracking. Reusable by any screen that renders a descriptor; no app
/// identifiers or service calls live here.
class SettingsFormController extends ChangeNotifier {
  final List<SettingsFieldSpec> fields;
  final Map<String, SettingsFieldSpec> _byKey;
  final Set<String> states;
  final Set<String> permissions;

  final Map<String, Object?> _values = {};
  final Map<String, Object?> _initial = {};
  final Map<String, bool> _secretSet = {};
  final Map<String, _SecretEdit> _secretEdits = {};
  final Map<String, String?> _serverErrors = {};
  final Set<String> _dirty = {};

  /// Monotonic edit counter per field. The form stays editable while a save is
  /// in flight, so a backend rejection can arrive after the user has already
  /// corrected that field. Capturing these counters with a snapshot lets
  /// [applyServerErrors] leave a stale reason off a field the user has changed
  /// since — otherwise the old reason would block a retry of a value the
  /// backend never saw.
  final Map<String, int> _editVersions = {};

  /// Backend-resolved flags, keyed by field. Absent entries fall back to the
  /// descriptor and the small local evaluator.
  final Map<String, SettingsResolvedField> resolved;

  /// `config_revision` of the resolved read this form was built from. Kept as
  /// the original read revision for honesty; never fabricated when omitted.
  final int? configRevision;

  /// The revision a write will carry. Equal to [configRevision] until the caller
  /// explicitly rebases after a conflict.
  int? _expectedRevision;

  /// Keys the backend still stores but the current descriptor no longer
  /// declares. The read carries names only — never values — so these can be
  /// reported as preserved-but-uneditable without inventing backend state.
  final List<String> unknownFields;

  /// Reads `config_revision` from a resolved settings read defensively. A
  /// scalar/string/malformed revision degrades to null rather than a made-up
  /// number that could turn a conflict into a silent overwrite.
  static int? configRevisionFromRead(dynamic resolvedRead) =>
      _coerceInt(_stringKeyedMap(resolvedRead)['config_revision']);

  /// Reads `unknown_fields` from a resolved settings read defensively. Names
  /// are reported, not values: the backend owns the preserved data and this
  /// client never reconstructs or writes it back.
  static List<String> unknownFieldsFromRead(dynamic resolvedRead) =>
      _stringList(_stringKeyedMap(resolvedRead)['unknown_fields']);

  /// Find the option a value denotes, treating a stringified scalar as the
  /// option's declared JSON type. An option value carries the type the backend
  /// expects, but a cached config or resolved read can serialise it as text
  /// (`"2"` for an int option, `"true"` for a bool one). `_valuesEqual`
  /// deliberately treats those as the same choice, so keeping the String would
  /// both send the wrong JSON type and crash the renderer (its dropdown items
  /// hold the canonical type). Adopt the option's value when it matches; leave
  /// genuinely unknown values untouched so the inline validator can still
  /// reject them instead of silently coercing them to a different choice.
  static SettingsEnumOption? _matchingEnumOption(
      SettingsFieldSpec spec, Object? value) {
    for (final option in spec.options) {
      if (_valuesEqual(option.value, value)) return option;
      if (value is! String) continue;
      final text = value.trim().toLowerCase();
      if (option.value is num) {
        final parsed = num.tryParse(text);
        if (parsed != null && _valuesEqual(parsed, option.value)) return option;
      } else if (option.value is bool) {
        if ((text == 'true' && option.value == true) ||
            (text == 'false' && option.value == false)) {
          return option;
        }
      }
    }
    return null;
  }

  static Object? _canonicalEnumValue(SettingsFieldSpec spec, Object? value) =>
      _matchingEnumOption(spec, value)?.value ?? value;

  /// Keep enum state inside the descriptor's current option set and at the
  /// option's declared type. A value saved under an older manifest may no longer
  /// be offered by the resolved schema; leaving it in form state means the
  /// dropdown shows a valid choice while a save writes the stale one straight
  /// back (the old dialog normalised the stored value, not just the display).
  /// Prefer the manifest default when it is still valid, otherwise the first
  /// option. This is local drift repair for the editable form; the backend stays
  /// authoritative on migration and flags a stored value it cannot honour as
  /// `valid: false`.
  static Object? _normalizeEnum(SettingsFieldSpec spec, Object? value) {
    if (spec.type != SettingsFieldType.enumType || spec.options.isEmpty) {
      return value;
    }
    final match = _matchingEnumOption(spec, value);
    if (match != null) return match.value;
    final fallback = spec.defaultValue;
    if (fallback != null) {
      final defaultMatch = _matchingEnumOption(spec, fallback);
      if (defaultMatch != null) return defaultMatch.value;
    }
    return spec.options.first.value;
  }

  /// A boolean flag from an unvalidated manifest or resolved read can arrive as
  /// `"true"`, `"1"` or `"yes"` instead of a JSON boolean. Keeping it a String
  /// renders an unchecked box and writes an untyped value back to the backend —
  /// the same defensiveness the old config dialog applied to its `required`
  /// flag, extended to the value itself. Absent values stay null so an unset
  /// boolean is still left to the backend default.
  static Object? _normalizeBoolean(SettingsFieldSpec spec, Object? value) =>
      spec.type == SettingsFieldType.boolean && value != null
          ? _coerceBool(value)
          : value;

  /// Numeric fields can arrive as JSON strings from a manifest or a resolved
  /// config (`"20"`), just as boolean flags arrive as `"true"`. Leaving them as
  /// String would put the wrong JSON type in [SettingsSnapshot.values] and in
  /// the PUT payload for an integer/number/duration field. Normalise parseable
  /// strings at every intake point; leave unparseable or non-finite text alone
  /// so the field's own validator reports it instead of silently coercing a
  /// fabricated zero.
  static Object? _normalizeNumeric(SettingsFieldSpec spec, Object? value) {
    if (!spec.isNumeric || value is! String) return value;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return value;
    if (spec.type == SettingsFieldType.integer) {
      final whole = int.tryParse(trimmed) ?? _wholeInt(double.tryParse(trimmed));
      return whole ?? value;
    }
    final parsed = double.tryParse(trimmed);
    return parsed != null && parsed.isFinite ? parsed : value;
  }

  /// A `json` field's typed value is its JSON text (what the codec's decode
  /// returns). A descriptor may declare a structured default instead, so fold it
  /// into text at intake; otherwise the value stays a map that the field's own
  /// validator rejects and a save would echo back untyped as a map.
  static Object? _normalizeJson(SettingsFieldSpec spec, Object? value) =>
      spec.type == SettingsFieldType.json &&
              value != null &&
              value is! String
          ? SettingsValueCodec.encode(spec, value)
          : value;

  /// A `list`/`array`/`object` value can arrive as JSON text from a manifest or
  /// a cached config (`"[1, 2]"`, `'{"a": 1}'`), just as numbers and booleans
  /// arrive as strings. Leaving it a String renders fine (the codec shows the
  /// text unchanged) but submits a string to a field the backend declared as a
  /// JSON array or object — a wrong type the form silently accepted. Decode it
  /// into the declared shape at intake.
  ///
  /// Never coerce across shapes or invent a value: text that is not valid JSON,
  /// or whose decoded shape does not match the declared type, is left alone so
  /// the field's own validator reports it instead of silently changing it.
  static Object? _normalizeStructured(SettingsFieldSpec spec, Object? value) {
    if (!spec.isStructured || value is! String) return value;
    final text = value.trim();
    if (text.isEmpty) return value;
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return value;
    }
    final shapeMatches = spec.type == SettingsFieldType.object
        ? decoded is Map
        : decoded is List;
    return shapeMatches ? decoded : value;
  }

  /// `string_list`/`host_list` fields are edited as comma-separated text but the
  /// backend expects a JSON array. A manifest default or a resolved config can
  /// arrive as `"a, b"` text; leaving it a String makes [SettingsSnapshot.values]
  /// hold the wrong JSON type and writes a scalar to an array field on save —
  /// even though the text box looks correct. Fold the same split the text codec
  /// uses into typed state at every intake point. Text that is not a list is
  /// never fabricated: the field's own validator reports incompatible shapes.
  static Object? _normalizeStringList(SettingsFieldSpec spec, Object? value) {
    if (!spec.isStringList || value is! String) return value;
    return value
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// The single normalisation pipeline for values entering typed form state,
  /// shared by construction and by programmatic edits (see [setValue]). A JSON
  /// manifest or a resolved config may serialise an integer as `20.0`; leaving
  /// that double in typed state would put the wrong JSON type in the settings
  /// PUT even though the text codec would have produced an `int`.
  ///
  /// A genuinely fractional double is left alone so the field's own validator
  /// reports it instead of silently truncating a value the user never entered.
  static Object? _normalizeValue(SettingsFieldSpec spec, Object? value,
      {bool normaliseStaleEnum = true}) {
    // Construction repairs a stale option to a valid choice; an edit keeps an
    // out-of-schema value untouched so the enum validator can reject it rather
    // than silently selecting a different one for the user.
    final enumHandled = normaliseStaleEnum
        ? _normalizeEnum(spec, value)
        : _canonicalEnumValue(spec, value);
    final normalized = _normalizeNumeric(spec, _normalizeJson(spec,
        _normalizeStructured(spec,
            _normalizeStringList(
                spec, _normalizeBoolean(spec, enumHandled)))));
    if (spec.type == SettingsFieldType.integer) {
      final whole = _wholeInt(normalized);
      if (whole != null) return whole;
    }
    return normalized;
  }

  /// Normalise the value a form starts from. See [_normalizeValue].
  static Object? _normalizeInitial(SettingsFieldSpec spec, Object? value) =>
      _normalizeValue(spec, value);

  SettingsFormController({
    required this.fields,
    Map<String, dynamic> values = const {},
    Map<String, bool> secretStates = const {},
    this.states = const {},
    this.permissions = const {},
    Map<String, SettingsResolvedField> resolvedFields = const {},
    dynamic configRevision,
    List<String> unknownFields = const [],
  })  : configRevision = _coerceInt(configRevision),
        _expectedRevision = _coerceInt(configRevision),
        unknownFields = List.unmodifiable(unknownFields),
        _byKey = {for (final f in fields) f.key: f},
       resolved = Map.unmodifiable(resolvedFields) {
    for (final field in fields) {
      _editVersions[field.key] = 0;
      if (field.isSecret) {
        // Never seed a secret value from the backend. Only its set/unset state
        // crosses the wire; the editor always starts empty.
        _secretSet[field.key] = secretStates[field.key] ?? false;
        _initial[field.key] = null;
        continue;
      }
      final initial = values[field.key] ?? field.defaultValue;
      final normalized = _normalizeInitial(field, initial);
      _values[field.key] = normalized;
      _initial[field.key] = normalized;
    }
  }

  /// Build a controller from raw descriptor/resolved-settings JSON.
  /// A resolved field's `value` is never read: the model cannot carry it, so a
  /// secret can never be prefilled from the backend.
  factory SettingsFormController.fromDescriptor({
    required List<dynamic> fieldJson,
    Map<String, dynamic> values = const {},
    List<dynamic> resolvedFields = const [],
    Set<String> states = const {},
    Set<String> permissions = const {},
    dynamic configRevision,
    List<String> unknownFields = const [],
  }) {
    final specs = fieldJson.map(SettingsFieldSpec.fromJson).toList();
    final resolved = <String, SettingsResolvedField>{};
    for (final raw in resolvedFields) {
      final field = SettingsResolvedField.fromJson(raw);
      if (field.key.isEmpty) continue;
      resolved[field.key] = field;
    }
    final secretStates = <String, bool>{
      for (final entry in resolved.entries)
        if (entry.value.isSet != null) entry.key: entry.value.isSet!,
    };
    return SettingsFormController(
      fields: specs,
      values: values,
      secretStates: secretStates,
      states: states,
      permissions: permissions,
      resolvedFields: resolved,
      configRevision: configRevision,
      unknownFields: unknownFields,
    );
  }

  /// Backend-preserved keys no longer in the descriptor, reported only. They
  /// are never editable or written back by this client.
  List<String> get preservedFieldNames => unknownFields;

  SettingsFieldSpec? spec(String key) => _byKey[key];

  Object? value(String key) => _values[key];

  /// All typed non-secret values currently in the form.
  Map<String, Object?> get currentValues => Map.unmodifiable(_values);

  bool isSecretSet(String key) => _secretSet[key] ?? false;

  /// Backend-owned timestamp for a resolved value, verbatim. For a secret this
  /// is the only "when was it set" evidence the client has — the value itself
  /// never crosses the wire. A field the read did not timestamp stays null; no
  /// date is fabricated locally.
  String? lastChangedAt(String key) => resolved[key]?.lastChangedAt;

  /// The text currently typed into a secret field (never a backend value).
  String? secretDraft(String key) => _secretEdits[key]?.value;

  bool hasSecretClear(String key) =>
      _secretEdits[key]?.kind == _SecretEditKind.clear;

  bool isDirty(String key) => _dirty.contains(key);

  Set<String> get dirtyKeys => Set.unmodifiable(_dirty);

  bool get hasChanges => _dirty.isNotEmpty;

  /// Per-field edit counters, captured before a write so a late rejection can
  /// be matched against the state the user actually submitted.
  Map<String, int> get editVersions => Map.unmodifiable(_editVersions);

  void _bumpEdit(String key) =>
      _editVersions[key] = (_editVersions[key] ?? 0) + 1;

  String? serverError(String key) => _serverErrors[key];

  SettingsEvalContext get _evalContext => SettingsEvalContext(
        values: _values,
        states: states,
        permissions: permissions,
      );

  SettingsResolvedField? resolvedField(String key) => resolved[key];

  /// The revision the next write will carry. Equal to [configRevision] until
  /// the caller explicitly rebases after a conflict.
  int? get expectedRevision => _expectedRevision;

  /// Rebase the write guard to a revision the backend reported in a 409.
  ///
  /// Deliberately explicit: the caller must first show the conflict and its
  /// changed field names and let the user decide to merge, reload or retry.
  /// Only `expected_revision` changes — never values, dirty flags or secret
  /// state — so a retry keeps the user's unsaved edits. Pass only a revision
  /// reported by the backend; inventing one would defeat the conflict guard.
  void rebaseExpectedRevision(int revision) {
    _expectedRevision = revision;
    notifyListeners();
  }

  /// Which scope supplied the effective value, when the backend reported it.
  String? source(String key) => resolved[key]?.source;

  /// `false` means the backend flagged the stored value as needing attention.
  bool? isValid(String key) => resolved[key]?.valid;

  /// Backend reasons a stored value needs attention, verbatim. These explain a
  /// read-time problem; they are deliberately not merged into
  /// [SettingsSaveException] errors, so they inform without blocking a save —
  /// the backend revalidates on write and stays authoritative. Editability is
  /// unchanged: an otherwise writable invalid field stays writable so the user
  /// can fix it (same rule as the agent settings surface).
  List<String> fieldProblems(String key) =>
      resolved[key]?.problems ?? const <String>[];

  /// Apply timing from the resolved read when present, descriptor otherwise.
  SettingsApplyTiming applyTiming(String key) =>
      resolved[key]?.apply ?? _byKey[key]?.apply ?? SettingsApplyTiming.unknown;

  bool isLocked(String key) {
    // A resolved read may add a lock the descriptor did not declare. It may not
    // silently loosen one the descriptor declared: policy may tighten a value
    // but never loosen it, so `locked_by` is a floor the client keeps even when
    // a resolved flag says otherwise.
    if (resolved[key]?.locked == true) return true;
    final spec = _byKey[key];
    return spec?.locked == true || (spec?.lockedBy.isNotEmpty ?? false);
  }

  /// A field is enabled when its descriptor has no `enabled_when` condition or
  /// that condition currently holds. Like visibility/requiredness this is the
  /// small client-side evaluator: the backend remains authoritative for policy,
  /// and an absent condition means "enabled" (not a hidden disabled field).
  /// Unknown field references evaluate to false, so a malformed descriptor
  /// cannot leave a control live that policy meant to disable.
  bool isEnabled(String key) {
    final spec = _byKey[key];
    if (spec == null) return false;
    final condition = spec.enabledWhen;
    return condition == null || condition.evaluate(_evalContext);
  }

  /// True only when `enabled_when` (not a policy lock or immutable timing) is
  /// what disables a field, so the renderer can explain why it is inert.
  bool isDisabledByCondition(String key) =>
      isEnabled(key) == false &&
      !isLocked(key) &&
      applyTiming(key) != SettingsApplyTiming.never;

  /// Whether the value belongs to the backend rather than the client: a
  /// policy lock, a derived value, or one that never applies locally. The
  /// client renders these but must not edit or write them back — the backend
  /// is the single source of truth for scope, policy and derived values.
  bool isBackendOwned(String key) =>
      isLocked(key) ||
      resolved[key]?.source == 'derived' ||
      applyTiming(key) == SettingsApplyTiming.never ||
      // An unknown type is shown as preserved, read-only JSON. Even when its
      // descriptor says `apply: immediate`, the host cannot interpret the value
      // or safely re-serialise it, so an edit must not reach the PUT: an atomic
      // rejection of that one field would block every other field's save.
      (_byKey[key]?.isUnsupported ?? false);

  bool isReadOnly(String key) => isBackendOwned(key) || !isEnabled(key);

  bool isVisible(String key) {
    final spec = _byKey[key];
    if (spec == null) return false;
    // Backend-resolved flags win: policy/state the client cannot see is why
    // they exist. The local evaluator is only the fallback.
    final resolvedVisible = resolved[key]?.visible;
    if (resolvedVisible != null) return resolvedVisible;
    final condition = spec.visibleWhen;
    return condition == null || condition.evaluate(_evalContext);
  }

  bool isRequired(String key) {
    final spec = _byKey[key];
    if (spec == null) return false;
    final resolvedRequired = resolved[key]?.required;
    if (resolvedRequired != null) return resolvedRequired;
    if (spec.required) return true;
    final condition = spec.requiredWhen;
    return condition != null && condition.evaluate(_evalContext);
  }

  /// Effective required flag for a visible field, accounting for conditions.
  bool isEffectivelyRequired(String key) => isRequired(key);

  void setValue(String key, Object? value) {
    final spec = _byKey[key];
    if (spec == null || spec.isSecret || isReadOnly(key)) return;
    // A corrected value makes the backend's earlier reason stale. Drop it so
    // local validation takes over and the user can retry; other fields keep
    // their server errors (the save is all-or-nothing until every one is fixed).
    _serverErrors.remove(key);
    // Normalise at every entry point, not just at construction: a caller may
    // seed a boolean or number from a cached config or a resolved read after
    // the form was built. Use the same pipeline as the initial value so a
    // whole-number double cannot become a double in an integer field's payload
    // (the text codec already normalises it, but callers set typed values too).
    final typed = _normalizeValue(spec, value, normaliseStaleEnum: false);
    final previous = _values[key];
    _values[key] = typed;
    if (!_valuesEqual(typed, previous)) _bumpEdit(key);
    _syncDirty(key, typed, _initial[key]);
    notifyListeners();
  }

  /// Parse text and store the typed value for a field. Surfaces parse errors
  /// through [validateText] rather than silently storing a string.
  void setText(String key, String text) {
    final spec = _byKey[key];
    if (spec == null || spec.isSecret || isReadOnly(key)) return;
    setValue(key, SettingsValueCodec.decode(spec, text).value);
  }

  void setSecretValue(String key, String text) {
    final spec = _byKey[key];
    if (spec == null || !spec.isSecret || isReadOnly(key)) return;
    _serverErrors.remove(key);
    // A blank box is not a value. Typing and then erasing must restore the
    // "unchanged" state: keep an already-set secret, leave an unset one unset.
    // Without this, '' would be submitted as a real write and markSaved would
    // flip is_set to true for an empty secret. Explicit clearing is only ever
    // done through clearSecret(), which writes null.
    if (text.trim().isEmpty) {
      resetSecret(key);
      return;
    }
    final previous = _secretEdits[key];
    _secretEdits[key] = _SecretEdit.setEdit(text);
    if (previous == null ||
        previous.kind != _SecretEditKind.setValue ||
        previous.value != text) {
      _bumpEdit(key);
    }
    _dirty.add(key);
    notifyListeners();
  }

  void clearSecret(String key) {
    final spec = _byKey[key];
    if (spec == null || !spec.isSecret || isReadOnly(key)) return;
    _serverErrors.remove(key);
    final previous = _secretEdits[key];
    _secretEdits[key] = _SecretEdit.clearEdit;
    if (previous?.kind != _SecretEditKind.clear) _bumpEdit(key);
    _dirty.add(key);
    notifyListeners();
  }

  /// Discard a pending secret edit (e.g. the user cleared then undid). A stale
  /// backend reason is discarded with it: reverting to the kept value clears
  /// the rejection just like typing a new one does.
  void resetSecret(String key) {
    final hadEdit = _secretEdits.remove(key) != null;
    final hadError = _serverErrors.remove(key) != null;
    if (hadEdit || hadError) {
      _dirty.remove(key);
      _bumpEdit(key);
      notifyListeners();
    }
  }

  void _syncDirty(String key, Object? current, Object? initial) {
    if (_valuesEqual(current, initial)) {
      _dirty.remove(key);
    } else {
      _dirty.add(key);
    }
  }

  /// Validate the controller's typed value for a field whose widget normalises
  /// what the user sees (an `enum` dropdown). [validateText] validates the text
  /// the user typed; here the stored value is authoritative, because the
  /// dropdown may display a valid choice while state still holds an
  /// out-of-schema value that must block the save.
  ///
  /// The guards mirror [validateText] so every field type gets the same
  /// defensiveness: a backend rejection is shown verbatim on the exact field,
  /// while a hidden, policy-owned or condition-disabled field the user cannot
  /// correct must not fail the whole all-or-nothing save.
  String? validateValue(String key) {
    final spec = _byKey[key];
    if (spec == null || !isVisible(key)) return null;
    final server = _serverErrors[key];
    if (server != null) return server;
    if (isBackendOwned(key) || isDisabledByCondition(key)) return null;
    return SettingsValidator.validate(
      spec,
      value(key),
      required: isRequired(key),
    );
  }

  /// Validate typed text for a field: parse errors first, then constraints.
  String? validateText(String key, String text) {
    final spec = _byKey[key];
    if (spec == null || !isVisible(key)) return null;
    final server = _serverErrors[key];
    if (server != null) return server;
    // A field disabled by `enabled_when` cannot be edited by the user, so local
    // constraints (especially a `required_when` that still holds) must not fail
    // the whole form and block every save. Its preserved value is still
    // submitted and the backend remains authoritative on what actually applies.
    // Server errors are returned above and still block: all-or-nothing saving.
    // A backend-owned field (policy lock such as `locked_by`, derived value,
    // immutable timing, unknown type) cannot be corrected by the user, so its
    // local constraints must not fail the whole form. Its value is still kept
    // and the backend remains authoritative on what actually applies.
    if (isBackendOwned(key) || isDisabledByCondition(key)) return null;
    final decoded = SettingsValueCodec.decode(spec, text);
    if (decoded.error != null) return decoded.error;
    return SettingsValidator.validate(
      spec,
      decoded.value,
      required: isRequired(key),
    );
  }

  /// Validate a secret's typed text. An already-set secret may be left blank to
  /// mean "keep existing"; a required, unset secret may not.
  String? validateSecret(String key, String text) {
    final spec = _byKey[key];
    if (spec == null || !isVisible(key)) return null;
    final server = _serverErrors[key];
    if (server != null) return server;
    // As with text fields, a secret the user cannot edit — disabled by
    // `enabled_when` or owned by a policy lock / derived source / immutable
    // timing — must not let a `required_when` block the entire form.
    if (isBackendOwned(key) || isDisabledByCondition(key)) return null;
    if (text.trim().isEmpty) {
      // Requiredness is about the value the write will leave behind, not the
      // flag from the original read: clicking Clear queues a null write, so a
      // secret that was set at read time is about to become unset. Treating the
      // stale is_set as satisfying 'required' would clear a required credential
      // and leave the capability needing configuration.
      final remainsSet = isSecretSet(key) && !hasSecretClear(key);
      if (isRequired(key) && !remainsSet) return tr('Required');
      return null;
    }
    return SettingsValidator.validate(spec, text, required: isRequired(key));
  }

  /// Apply the backend's per-field reasons verbatim.
  ///
  /// [submittedVersions] is the [editVersions] map captured with the rejected
  /// snapshot. A field edited since that snapshot has already been corrected by
  /// the user: stamping it with the old reason would show an error for a value
  /// the backend never saw and block the retry. Callers that apply errors
  /// without a snapshot keep the original, unconditional behaviour.
  void applyServerErrors(Map<String, String> errors,
      [Map<String, int>? submittedVersions]) {
    final accepted = <String, String>{};
    for (final entry in errors.entries) {
      if (submittedVersions != null &&
          (submittedVersions[entry.key] ?? 0) !=
              (_editVersions[entry.key] ?? 0)) {
        continue;
      }
      accepted[entry.key] = entry.value;
    }
    _serverErrors
      ..clear()
      ..addAll(accepted);
    notifyListeners();
  }

  /// The current submission result, including dirty state and secret writes.
  SettingsSnapshot get snapshot {
    final secretWrites = <String, Object?>{};
    for (final entry in _secretEdits.entries) {
      // Mirror `writableKeys`: a policy-locked, derived or never-apply secret
      // belongs to the backend. Its edit must not reach the PUT as a `secrets`
      // entry — that would clear or overwrite a value the client does not own,
      // silently loosening a policy lock. Secrets are not in `_values`, so the
      // `values` filter alone cannot protect them.
      if (isBackendOwned(entry.key)) continue;
      final edit = entry.value;
      secretWrites[entry.key] =
          edit.kind == _SecretEditKind.clear ? null : edit.value;
    }
    final dirtyValues = <String, Object?>{
      for (final key in _dirty)
        if (_byKey[key]?.isSecret == false) key: _values[key],
    };
    return SettingsSnapshot(
      values: Map.from(_values),
      dirtyValues: dirtyValues,
      secretWrites: secretWrites,
      dirtyKeys: Set.from(_dirty),
      writableKeys: {
        for (final key in _values.keys)
          if (!isBackendOwned(key)) key,
      },
      expectedRevision: _expectedRevision,
    );
  }

  /// Call after a successful save with the exact snapshot handed to the writer.
  ///
  /// Only the edits in that snapshot are folded into the saved baseline. A
  /// value the user changed while the request was in flight was never sent, so
  /// it must stay dirty — otherwise the form reports "saved" while the backend
  /// still holds the older value, and a later retry never carries the edit.
  /// Passing no snapshot keeps the original contract for callers that reconcile
  /// state by other means: every current edit is treated as saved.
  void markSaved([SettingsSnapshot? submitted]) {
    if (submitted == null) {
      for (final key in _dirty) {
        final edit = _secretEdits[key];
        if (edit != null) {
          _secretSet[key] = edit.kind == _SecretEditKind.setValue;
        } else {
          _initial[key] = _values[key];
        }
      }
      _secretEdits.clear();
      _dirty.clear();
      _serverErrors.clear();
      notifyListeners();
      return;
    }

    for (final key in submitted.dirtyKeys) {
      final spec = _byKey[key];
      if (spec?.isSecret ?? false) {
        // A backend-owned secret is filtered out of secretWrites, so nothing
        // was written for it: leave its draft and dirty flag alone.
        if (!submitted.secretWrites.containsKey(key)) continue;
        final savedWrite = submitted.secretWrites[key];
        // The backend's set/unset state is now known even if a newer draft was
        // typed on top of it while the write was in flight.
        _secretSet[key] = savedWrite != null;
        final pending = _secretEdits[key];
        // An erased box has no pending edit: "keep the saved value" is already
        // true once the write succeeds, so that case stays clean too.
        final stillSubmitted = pending == null ||
            (savedWrite == null
                ? pending.kind == _SecretEditKind.clear
                : pending.kind == _SecretEditKind.setValue &&
                    pending.value == savedWrite);
        if (stillSubmitted) {
          _secretEdits.remove(key);
          _dirty.remove(key);
        } else {
          // A newer set/clear was queued during the request: it is unsaved.
          _dirty.add(key);
        }
        continue;
      }
      // Fold the submitted value, not the current one: the user may have
      // edited this field again after the snapshot was taken.
      _initial[key] = submitted.values[key];
      _syncDirty(key, _values[key], _initial[key]);
    }
    _serverErrors.clear();
    notifyListeners();
  }
}

// ---------------------------------------------------------------------------
// Defensive wire helpers
// ---------------------------------------------------------------------------

/// A value that `jsonEncode` cannot serialise (it throws rather than emitting
/// `null`), so it must never enter a settings PUT payload.
bool _isUnsendable(Object? value) => value is num && !value.isFinite;

/// Field-level validation messages on a resolved settings field. The backend
/// sends either plain strings or `{code, message}` entries in `problems` (or
/// `warnings`); both are carried through verbatim, and unknown shapes are
/// skipped rather than turned into a fabricated reason. Mirrors the parser used
/// by the agent settings surface so the two read the same contract alike.
List<String> _parseFieldProblems(Object? raw) {
  if (raw is! List) return const <String>[];
  final problems = <String>[];
  for (final entry in raw) {
    final String? text;
    if (entry is String) {
      text = entry;
    } else if (entry is Map) {
      final map = _stringKeyedMap(entry);
      final message = map['message'];
      final code = map['code'];
      text = message is String
          ? message
          : code is String
              ? code
              : null;
    } else {
      text = null;
    }
    if (text != null && text.isNotEmpty) problems.add(text);
  }
  return List<String>.unmodifiable(problems);
}

Map<String, dynamic> _stringKeyedMap(dynamic raw) {
  if (raw is! Map) return const {};
  final result = <String, dynamic>{};
  raw.forEach((key, value) {
    result[key.toString()] = value;
  });
  return result;
}

String _coerceString(dynamic value, String fallback) {
  if (value == null) return fallback;
  return value.toString();
}

bool _coerceBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    switch (value.trim().toLowerCase()) {
      case 'true':
      case '1':
      case 'yes':
      case 'y':
      case 'on':
        return true;
    }
  }
  return false;
}

/// The one definition of "a whole integer" shared by the codec, validator and
/// form state. `double.tryParse('Infinity')` is finite-checked so `toInt()` can
/// never throw on a hostile descriptor value.
int? _wholeInt(Object? value) {
  if (value is int) return value;
  if (value is double && value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  return null;
}

int? _coerceInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

num? _coerceDouble(dynamic value) {
  if (value is num) return value;
  if (value is String) return num.tryParse(value.trim());
  return null;
}

List<String> _stringList(dynamic value) {
  if (value is! List) return const [];
  return value.map((e) => e.toString()).toList();
}

bool _valuesEqual(Object? a, Object? b) {
  if (a == b) return true;
  if (a is num && b is num) return a.toDouble() == b.toDouble();
  if (a is bool || b is bool) return a is bool && b is bool && a == b;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_valuesEqual(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    return jsonEncode(a) == jsonEncode(b);
  }
  if (a == null || b == null) return false;
  return a.toString() == b.toString();
}

/// Above this many decimal places a descriptor's `decimals` is treated as
/// malformed: scaling by 10^n would overflow for ordinary values, and the host
/// cannot explain so fine a constraint. Ignoring it is safer than blocking all
/// saves with a fabricated limit.
const int _maxConstrainedDecimals = 12;

/// Whether [value] lies on the grid `base, base + step, base + 2*step, ...`.
/// A tolerance absorbs binary floating-point noise (0.3 / 0.1 is not exactly
/// 3) without accepting a genuinely off-grid value such as 0.35.
bool _isOnStep(num value, num step, num base) {
  final steps = (value - base) / step;
  if (!steps.isFinite) return false;
  final relative = steps.abs() * 1e-15;
  final tolerance = relative > 1e-9 ? relative : 1e-9;
  return (steps - steps.round()).abs() <= tolerance;
}

/// Whether [value] carries more than [decimals] digits after the point.
/// Scaling and rounding avoids string formatting a double, which can expose
/// binary noise (`0.1 + 0.2` -> `0.30000000000000004`) as a false violation.
bool _exceedsDecimals(num value, int decimals) {
  final scaled = value.toDouble() * _pow10(decimals);
  if (!scaled.isFinite) return false; // cannot judge; do not block a save
  final relative = scaled.abs() * 1e-15;
  final tolerance = relative > 1e-9 ? relative : 1e-9;
  return (scaled - scaled.round()).abs() > tolerance;
}

double _pow10(int exponent) {
  var result = 1.0;
  for (var i = 0; i < exponent; i++) {
    result *= 10;
  }
  return result;
}

String _formatNum(num value) =>
    value == value.round() ? value.round().toString() : value.toString();
