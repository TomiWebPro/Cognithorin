import 'dart:convert';

import '../../l10n/l10n.dart';
import '../../services/api_service/models.dart';

/// A truthful, read-only observation about whether an installation has stored
/// values for the fields its manifest declares required.
///
/// This is deliberately NOT a `needs_configuration` lifecycle state. The backend
/// today has no config validation, no config revisions, and no way to block
/// enablement; claiming it had a validated state would invent semantics. The
/// host only reads two things the backend already returns — the manifest's
/// `config_schema` and the installation's stored config — and reports which
/// declared-required fields have neither a stored value nor a declared default.
///
/// Nothing is disabled on this basis: Configure stays available so the user can
/// act, enable is never withheld, and [missingConfigNotice] says plainly that
/// the backend does not enforce the declaration. Field keys are the only text
/// surfaced; stored values (including secrets) are never echoed.
class ConfigReadiness {
  const ConfigReadiness({
    required this.missingFields,
    required this.declaredRequiredFields,
    required this.schemaReadable,
  });

  /// Manifest field keys that are declared required but have neither a stored
  /// value nor a usable declared default.
  final List<String> missingFields;

  /// How many fields the manifest declares required. Zero means there is no
  /// declaration to compare against, even when the schema is readable.
  final int declaredRequiredFields;

  /// False when the manifest or its `config_schema` cannot be read at all. A
  /// malformed descriptor is a different problem (reported by the Configure
  /// path) and must not be presented as "needs configuration".
  final bool schemaReadable;

  bool get needsAttention => missingFields.isNotEmpty;

  /// Short label for the lifecycle row. The full, honest explanation is in the
  /// tooltip so a narrow row never truncates the backend-gap caveat.
  String get label => needsAttention
      ? tr('Needs configuration: {0}', [missingFields.join(', ')])
      : '';

  /// Compact label for a collapsed catalog row, where listing every field key
  /// would crowd out the lifecycle chip. Only the count is shown here; the
  /// field names and the backend-gap caveat stay in [explanation]'s tooltip.
  String get chipLabel =>
      needsAttention ? tr('Needs config ({0})', [missingFields.length]) : '';

  static String get missingConfigNotice =>
      tr('This backend does not validate settings or block enablement — review these fields in Configure.');

  /// The full explanation, including the backend gap. Never includes values.
  String get explanation => needsAttention
      ? tr('No stored value or declared default for: {0}. {1}', [missingFields.join(', '), missingConfigNotice])
      : '';
}

/// Reads a required flag defensively. The manifest JSON is proxied verbatim by
/// the backend, so a hand-edited descriptor can carry "true"/"1" instead of a
/// JSON boolean; a bare `== true` would silently treat that field as optional.
bool _isRequired(dynamic value) {
  if (value is bool) return value;
  final raw = value?.toString().trim().toLowerCase();
  return raw == 'true' || raw == '1' || raw == 'yes';
}

String _fieldKey(dynamic field) {
  if (field is! Map) return '';
  // v1 manifests name fields with `name`; descriptor-shaped ones use `key`.
  final raw = field['key'] ?? field['name'];
  return raw == null ? '' : raw.toString().trim();
}

bool _hasUsableDefault(dynamic value) =>
    value != null && value.toString().trim().isNotEmpty;

/// Derive [ConfigReadiness] from the two pieces of backend data the Apps tab
/// already holds: the registry record's manifest and the installation's stored
/// config. Pure and schema-driven — no app identifiers or per-app rules.
ConfigReadiness inspectConfigReadiness(
  AppRecord app,
  AgentAppRecord installation,
) {
  const unreadable = ConfigReadiness(
    missingFields: <String>[],
    declaredRequiredFields: 0,
    schemaReadable: false,
  );

  final manifestText = app.manifest;
  if (manifestText == null || manifestText.isEmpty) return unreadable;

  Object? manifest;
  try {
    manifest = jsonDecode(manifestText);
  } catch (_) {
    return unreadable;
  }
  if (manifest is! Map) return unreadable;
  final schema = manifest['config_schema'];
  if (schema is! List) return unreadable;

  Map<String, dynamic> stored = const <String, dynamic>{};
  final configText = installation.config;
  if (configText != null && configText.isNotEmpty) {
    try {
      final decoded = jsonDecode(configText);
      if (decoded is Map) {
        stored = decoded.map((k, v) => MapEntry<String, dynamic>(k.toString(), v));
      }
    } catch (_) {
      // A broken stored config is reported by the Configure dialog; here it
      // just means no value can be read from it.
    }
  }

  final missing = <String>[];
  var requiredCount = 0;
  for (final entry in schema) {
    if (!_isRequired(entry is Map ? entry['required'] : null)) continue;
    requiredCount++;
    final key = _fieldKey(entry);
    if (key.isEmpty) continue;
    if (missing.contains(key)) continue;
    final hasStored = stored.containsKey(key) &&
        stored[key] != null &&
        stored[key].toString().trim().isNotEmpty;
    final hasDefault = entry is Map &&
        _hasUsableDefault(entry['default']);
    if (!hasStored && !hasDefault) missing.add(key);
  }

  return ConfigReadiness(
    missingFields: List<String>.unmodifiable(missing),
    declaredRequiredFields: requiredCount,
    schemaReadable: true,
  );
}
