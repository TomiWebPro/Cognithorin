/// Canonical, descriptor-driven field schema for capability settings.
///
/// The backend's current `config_schema` is a flat list with only
/// `name`/`type`/`label`/`description`/`required`/`default`/`enum` keys, and it
/// calls secret fields `password`. This library normalises that wire shape into
/// the v2 vocabulary from `CAPABILITY_PLUGIN_API.md` without inventing state:
/// unknown types and unrecognised keys are preserved rather than dropped, and
/// every parser tolerates the scalar echoes the unvalidated backend can emit.
library;

/// Canonical field types understood by the host.
///
/// [password] on the wire maps to [secret]; unknown wire types map to [unknown]
/// but keep their original spelling in [FieldSchema.rawType] so a later host
/// can re-interpret them.
enum CapabilityFieldType {
  string,
  secret,
  integer,
  number,
  boolean,
  enumeration,
  path,
  directory,
  hostList,
  stringList,
  duration,
  json,
  unknown;

  static CapabilityFieldType fromWire(String raw) {
    switch (raw) {
      case 'string':
        return CapabilityFieldType.string;
      case 'password':
      // v1 manifests call secret fields `password`. The canonical vocabulary
      // uses `secret`; never echo the plaintext type back to a renderer.
      case 'secret':
        return CapabilityFieldType.secret;
      case 'integer':
        return CapabilityFieldType.integer;
      case 'number':
      case 'float':
        return CapabilityFieldType.number;
      case 'bool':
      case 'boolean':
        return CapabilityFieldType.boolean;
      case 'enum':
        return CapabilityFieldType.enumeration;
      case 'path':
        return CapabilityFieldType.path;
      case 'directory':
        return CapabilityFieldType.directory;
      case 'host_list':
        return CapabilityFieldType.hostList;
      case 'string_list':
        return CapabilityFieldType.stringList;
      case 'duration':
        return CapabilityFieldType.duration;
      case 'json':
        return CapabilityFieldType.json;
      default:
        return CapabilityFieldType.unknown;
    }
  }

  /// Canonical wire spelling used by the host-contract support sets. The v1
  /// spelling `password` is not a canonical type: it is normalised to
  /// [secret] by [fromWire] before support is checked.
  String get wireName {
    switch (this) {
      case CapabilityFieldType.string:
        return 'string';
      case CapabilityFieldType.secret:
        return 'secret';
      case CapabilityFieldType.integer:
        return 'integer';
      case CapabilityFieldType.number:
        return 'number';
      case CapabilityFieldType.boolean:
        return 'boolean';
      case CapabilityFieldType.enumeration:
        return 'enum';
      case CapabilityFieldType.path:
        return 'path';
      case CapabilityFieldType.directory:
        return 'directory';
      case CapabilityFieldType.hostList:
        return 'host_list';
      case CapabilityFieldType.stringList:
        return 'string_list';
      case CapabilityFieldType.duration:
        return 'duration';
      case CapabilityFieldType.json:
        return 'json';
      case CapabilityFieldType.unknown:
        return '';
    }
  }
}

/// When a saved field value takes effect.
enum CapabilityApplyTiming {
  immediate,
  nextTurn,
  restart,
  enable,
  never,
  unknown;

  static CapabilityApplyTiming fromWire(String raw) {
    switch (raw) {
      case 'immediate':
        return CapabilityApplyTiming.immediate;
      case 'next_turn':
        return CapabilityApplyTiming.nextTurn;
      case 'restart':
        return CapabilityApplyTiming.restart;
      case 'enable':
        return CapabilityApplyTiming.enable;
      case 'never':
        return CapabilityApplyTiming.never;
      default:
        return CapabilityApplyTiming.unknown;
    }
  }
}

/// An option of an `enum` field. v1 manifests supply bare strings; v2
/// descriptors supply `{value, label}` objects. Both normalise here.
class EnumOption {
  final Object? value;
  final String label;

  const EnumOption({required this.value, required this.label});

  static List<EnumOption> parse(Object? raw) {
    // v1 manifests emit `enum` as a list of strings, but the unvalidated
    // backend can echo a bare scalar. Treat that as a single option rather
    // than silently dropping the constraint.
    if (raw == null) return const [];
    final values = raw is List ? raw : [raw];
    return values.map((e) {
      if (e is Map) {
        final m = Map<String, dynamic>.from(e);
        final v = m['value'];
        return EnumOption(value: v, label: m['label']?.toString() ?? v.toString());
      }
      return EnumOption(value: e, label: e.toString());
    }).toList();
  }
}

/// A declarative visibility/requirement/enabled condition.
///
/// Conditions are evaluated by the backend; the host only carries them so a
/// renderer can explain *why* a field is shown or required. The raw map is kept
/// so an older client never silently drops a newer condition operator.
class FieldCondition {
  final Map<String, dynamic> raw;

  const FieldCondition(this.raw);

  bool get isEmpty => raw.isEmpty;

  /// `state` may be a single string (`"enabled"`) or a list of states.
  List<String> get stateValues {
    final v = raw['state'];
    if (v is String) return [v];
    if (v is List) return v.map((e) => e.toString()).toList();
    return const [];
  }

  String? get field => raw['field']?.toString();
  String? get op => raw['op']?.toString();
  Object? get value => raw['value'];

  /// Every operator declared in this condition, including those nested under
  /// `all`, `any` and `not` (CAPABILITY_PLUGIN_API.md §5.2).
  ///
  /// Conditions are evaluated by the backend; the host only carries them so a
  /// renderer can explain *why* a field is shown or required. An operator the
  /// host cannot explain must still be named as unsupported — checking only
  /// the top-level `op` would let a newer operator hide below a boolean node
  /// and be silently rendered as understood. Depth is capped so an unvalidated
  /// descriptor cannot overflow the stack; unknown shapes are ignored rather
  /// than crashing a catalog load.
  List<String> allOps() => _collectOps(raw, 0).toSet().toList();

  static const int _maxConditionDepth = 16;

  static List<String> _collectOps(Object? node, int depth) {
    final out = <String>[];
    if (depth > _maxConditionDepth || node is! Map) return out;
    final op = node['op']?.toString();
    if (op != null && op.isNotEmpty) out.add(op);
    for (final key in const <String>['all', 'any']) {
      final children = node[key];
      if (children is List) {
        for (final child in children) {
          out.addAll(_collectOps(child, depth + 1));
        }
      }
    }
    if (node.containsKey('not')) {
      out.addAll(_collectOps(node['not'], depth + 1));
    }
    return out;
  }
}

/// A single configurable field, projected from a manifest's `config_schema`
/// (v1) or `installation_settings.fields` / an action/section field list (v2).
class FieldSchema {
  final String key;
  final CapabilityFieldType type;
  final String rawType;
  final String label;
  final String description;
  final bool required;
  final Object? defaultValue;
  final bool secret;
  final CapabilityApplyTiming apply;

  /// Declared apply timing before normalisation. Kept so a descriptor that
  /// declares a timing the host does not understand can be named explicitly
  /// instead of being confused with a field that declared no timing at all
  /// (both normalise to [CapabilityApplyTiming.unknown]).
  final String rawApply;
  final String group;
  final int order;
  final bool advanced;
  final FieldCondition? visibleWhen;
  final FieldCondition? requiredWhen;
  final FieldCondition? enabledWhen;
  final List<String> lockedBy;
  final bool deprecated;
  final String? replacedBy;
  final List<EnumOption> options;
  final num? min;
  final num? max;
  final num? step;
  final int? minLength;
  final int? maxLength;
  final int? minItems;
  final int? maxItems;
  final int? decimals;
  final String? pattern;
  final bool multiline;

  /// Unrecognised manifest keys, preserved for round-tripping/reinterpretation.
  final Map<String, dynamic> unknownFields;

  const FieldSchema({
    required this.key,
    this.type = CapabilityFieldType.string,
    this.rawType = 'string',
    this.label = '',
    this.description = '',
    this.required = false,
    this.defaultValue,
    this.secret = false,
    this.apply = CapabilityApplyTiming.unknown,
    this.rawApply = '',
    this.group = '',
    this.order = 0,
    this.advanced = false,
    this.visibleWhen,
    this.requiredWhen,
    this.enabledWhen,
    this.lockedBy = const [],
    this.deprecated = false,
    this.replacedBy,
    this.options = const [],
    this.min,
    this.max,
    this.step,
    this.minLength,
    this.maxLength,
    this.minItems,
    this.maxItems,
    this.decimals,
    this.pattern,
    this.multiline = false,
    this.unknownFields = const {},
  });

  factory FieldSchema.fromJson(Map<String, dynamic> json) {
    final rawType = (json['type'] ?? 'string').toString();
    final type = CapabilityFieldType.fromWire(rawType);
    // A secret is write-only. The unvalidated v1 backend can echo a plaintext
    // `default` on a `password` field; never carry it into the canonical schema
    // where a renderer could prefill or display it. The original map is left
    // untouched and the adapter preserves the raw manifest separately, so a
    // later host can still re-interpret the source verbatim.
    final secret = type == CapabilityFieldType.secret || _bool(json['secret']);
    final consumed = <String>{
      'name',
      'key',
      'type',
      'label',
      'description',
      'required',
      'default',
      'secret',
      'apply',
      'group',
      'order',
      'advanced',
      'visible_when',
      'required_when',
      'enabled_when',
      'locked_by',
      'deprecated',
      'replaced_by',
      'enum',
      'options',
      'min',
      'max',
      'step',
      'min_length',
      'max_length',
      'min_items',
      'max_items',
      'decimals',
      'pattern',
      'multiline',
    };
    final unknown = Map<String, dynamic>.from(json)
      ..removeWhere((k, _) => consumed.contains(k));

    return FieldSchema(
      // v1 uses `name`, v2 uses `key`. Coerce scalars so a malformed entry
      // cannot take down the whole schema decode.
      key: (json['key'] ?? json['name'] ?? '').toString(),
      type: type,
      rawType: rawType,
      label: (json['label'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      required: _bool(json['required']),
      defaultValue: secret ? null : json['default'],
      secret: secret,
      apply: CapabilityApplyTiming.fromWire((json['apply'] ?? '').toString()),
      rawApply: (json['apply'] ?? '').toString(),
      group: (json['group'] ?? '').toString(),
      order: _int(json['order'], 0),
      advanced: _bool(json['advanced']),
      visibleWhen: _condition(json['visible_when']),
      requiredWhen: _condition(json['required_when']),
      enabledWhen: _condition(json['enabled_when']),
      lockedBy: _stringList(json['locked_by']),
      deprecated: _bool(json['deprecated']),
      replacedBy: json['replaced_by']?.toString(),
      options: EnumOption.parse(json['options'] ?? json['enum']),
      min: _num(json['min']),
      max: _num(json['max']),
      step: _num(json['step']),
      minLength: _intOrNull(json['min_length']),
      maxLength: _intOrNull(json['max_length']),
      minItems: _intOrNull(json['min_items']),
      maxItems: _intOrNull(json['max_items']),
      decimals: _intOrNull(json['decimals']),
      pattern: json['pattern']?.toString(),
      multiline: _bool(json['multiline']),
      unknownFields: unknown,
    );
  }

  static FieldCondition? _condition(Object? v) =>
      v is Map ? FieldCondition(Map<String, dynamic>.from(v)) : null;

  static bool _bool(Object? v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) {
      final s = v.toLowerCase();
      return s == 'true' || s == '1' || s == 'yes';
    }
    return false;
  }

  static int _int(Object? v, int fallback) => _intOrNull(v) ?? fallback;

  static int? _intOrNull(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  static num? _num(Object? v) {
    if (v is num) return v;
    if (v is String) return num.tryParse(v);
    return null;
  }

  static List<String> _stringList(Object? v) {
    if (v is List) return v.map((e) => e.toString()).toList();
    if (v == null) return const [];
    return [v.toString()];
  }
}
