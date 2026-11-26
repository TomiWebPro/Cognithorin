import 'dart:convert';
import 'dart:io';

/// The host capabilities advertised by `GET /capabilities`
/// (CAPABILITY_PLUGIN_API.md §3). Descriptor fixtures are validated against
/// this advertised set: anything not declared here is *unsupported* — never
/// silently rendered, coerced, or dropped. Keeping this in test/ (not lib/)
/// means the guard does not depend on an implementation that is still being
/// built by another area.
class HostContract {
  final Set<int> descriptorVersions;
  final Set<String> fieldTypes;
  final Set<String> conditionOps;
  final Set<String> surfaceTypes;
  final Set<String> actionTypes;
  final Set<String> applyTimings;

  const HostContract({
    required this.descriptorVersions,
    required this.fieldTypes,
    required this.conditionOps,
    required this.surfaceTypes,
    required this.actionTypes,
    required this.applyTimings,
  });

  /// Mirrors the `host_contract` block of GET /capabilities in
  /// CAPABILITY_PLUGIN_API.md §3, plus the apply timings from §5.5.
  static const advertised = HostContract(
    descriptorVersions: {1, 2},
    fieldTypes: {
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
    },
    conditionOps: {'eq', 'neq', 'in', 'not_in', 'exists', 'matches', 'gt', 'lt'},
    surfaceTypes: {'status', 'messages', 'table', 'timeline', 'detail'},
    actionTypes: {'form', 'message', 'button'},
    applyTimings: {'immediate', 'next_turn', 'restart', 'enable', 'never'},
  );
}

/// Load a descriptor/manifest fixture, failing loudly on absence, malformed
/// JSON or a non-object root. A guard that silently skips a missing fixture
/// would give a false sense of safety.
Map<String, dynamic> loadDescriptorFixture(File file) {
  if (!file.existsSync()) {
    throw StateError('Missing descriptor fixture: ${file.path}');
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw StateError('Malformed descriptor fixture ${file.path}: $error');
  }
  if (decoded is! Map<String, dynamic>) {
    throw StateError('Descriptor fixture must be a JSON object: ${file.path}');
  }
  return decoded;
}

List<Map<String, dynamic>> objectList(Object? value, String field) {
  if (value == null) return const <Map<String, dynamic>>[];
  if (value is! List) throw FormatException('$field must be a list');
  final out = <Map<String, dynamic>>[];
  for (final entry in value) {
    if (entry is! Map<String, dynamic>) {
      throw FormatException('$field entries must be objects');
    }
    out.add(entry);
  }
  return out;
}

String stringOf(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('$key must be a non-empty string');
  }
  return value;
}

/// Names of v1 `config_schema` entries (keyed by `name`).
List<String> v1ConfigKeys(Map<String, dynamic> manifest) => objectList(
      manifest['config_schema'],
      'config_schema',
    ).map((field) => stringOf(field, 'name')).toList();

/// Keys of v2 `installation_settings.fields` entries (keyed by `key`).
List<String> v2FieldKeys(Map<String, dynamic> descriptor) =>
    installationFields(descriptor).map((f) => stringOf(f, 'key')).toList();

List<Map<String, dynamic>> installationFields(Map<String, dynamic> descriptor) {
  final settings = descriptor['installation_settings'];
  if (settings is! Map<String, dynamic>) return const <Map<String, dynamic>>[];
  return objectList(settings['fields'], 'installation_settings.fields');
}

List<Map<String, dynamic>> surfaces(Map<String, dynamic> descriptor) {
  final ui = descriptor['ui'];
  if (ui is! Map<String, dynamic>) return const <Map<String, dynamic>>[];
  return objectList(ui['surfaces'], 'ui.surfaces');
}

List<Map<String, dynamic>> actions(Map<String, dynamic> descriptor) {
  final ui = descriptor['ui'];
  if (ui is! Map<String, dynamic>) return const <Map<String, dynamic>>[];
  return objectList(ui['actions'], 'ui.actions');
}

Iterable<Map<String, dynamic>> _conditionsIn(Map<String, dynamic> descriptor) sync* {
  for (final field in installationFields(descriptor)) {
    for (final key in const ['visible_when', 'required_when', 'enabled_when']) {
      final condition = field[key];
      if (condition is Map<String, dynamic>) yield condition;
    }
  }
  for (final item in [...surfaces(descriptor), ...actions(descriptor)]) {
    final condition = item['visible_when'];
    if (condition is Map<String, dynamic>) yield condition;
  }
}

/// Every part of [descriptor] the advertised host does not understand.
///
/// An empty list means the host can render the whole descriptor. A non-empty
/// list is what an "unsupported by this client" state must name, rather than
/// crashing or silently ignoring the contribution.
List<String> unsupportedContributions(
  Map<String, dynamic> descriptor,
  HostContract host,
) {
  final out = <String>[];
  final version = descriptor['schema_version'];
  if (version is! int || !host.descriptorVersions.contains(version)) {
    out.add('descriptor schema_version $version');
  }
  for (final field in installationFields(descriptor)) {
    final key = field['key'];
    final type = field['type'];
    if (type is! String || !host.fieldTypes.contains(type)) {
      out.add("field '$key' type '$type'");
    }
    final apply = field['apply'];
    if (apply is String && !host.applyTimings.contains(apply)) {
      out.add("field '$key' apply '$apply'");
    }
  }
  for (final condition in _conditionsIn(descriptor)) {
    final op = condition['op'];
    if (op is String && !host.conditionOps.contains(op)) {
      out.add("condition op '$op'");
    }
  }
  for (final surface in surfaces(descriptor)) {
    final type = surface['type'];
    if (type is! String || !host.surfaceTypes.contains(type)) {
      out.add("surface '${surface['id']}' type '$type'");
    }
  }
  for (final action in actions(descriptor)) {
    final type = action['type'];
    if (type is! String || !host.actionTypes.contains(type)) {
      out.add("action '${action['id']}' type '$type'");
    }
  }
  return out;
}

/// Secret fields that leak a value in a descriptor. Secrets are write-only:
/// a descriptor must carry no `default` and no `value` for a secret, because
/// neither may ever be returned to or echoed by the client.
List<String> secretsWithValues(Map<String, dynamic> descriptor) {
  final leaking = <String>[];
  for (final field in installationFields(descriptor)) {
    if (field['type'] != 'secret') continue;
    final hasDefault = field.containsKey('default') && field['default'] != null;
    final echoesValue = field.containsKey('value');
    if (hasDefault || echoesValue) leaking.add('${field['key']}');
  }
  return leaking;
}
