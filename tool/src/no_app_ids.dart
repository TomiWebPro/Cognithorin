import 'dart:convert';
import 'dart:io';

/// One no-app-ID guard violation found in central client code.
class AppIdViolation {
  /// Path (as scanned) of the offending file.
  final String file;

  /// 1-based line number of the offending line.
  final int line;

  /// Machine-readable rule name, e.g. `hardcoded_id` or `app_specific_branch`.
  final String rule;

  /// Human-readable explanation of what was found.
  final String detail;

  const AppIdViolation({
    required this.file,
    required this.line,
    required this.rule,
    required this.detail,
  });

  @override
  String toString() => '$file:$line [$rule] $detail';
}

/// Walk [start] and its ancestors until a directory containing `pubspec.yaml`
/// is found. Used by both the CLI and the tests so neither depends on cwd.
Directory findPackageRoot([Directory? start]) {
  Directory dir = start ?? Directory.current;
  while (true) {
    final pubspec = File('${dir.path}${Platform.pathSeparator}pubspec.yaml');
    if (pubspec.existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Could not locate pubspec.yaml from ${dir.path}',
      );
    }
    dir = parent;
  }
}

/// Load the known app-ID list from a versioned fixture.
///
/// This fails loudly when the fixture is missing, empty, or malformed: a guard
/// with no IDs would pass vacuously and give a false sense of safety.
List<String> loadKnownAppIds(
  Directory root, {
  String relativePath = 'test/fixtures/app_ids.json',
}) {
  final segments = relativePath.split('/');
  final file = File(
    '${root.path}${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}',
  );
  if (!file.existsSync()) {
    throw StateError('Missing app-id fixture: ${file.path}');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw StateError('Malformed app-id fixture ${file.path}: $error');
  }
  if (decoded is! Map<String, dynamic>) {
    throw StateError('App-id fixture must be a JSON object: ${file.path}');
  }
  final Object? raw = decoded['app_ids'];
  if (raw is! List || raw.isEmpty) {
    throw StateError('app_ids must be a non-empty list in ${file.path}');
  }

  // Mirror the plugin-id validation rule in CAPABILITY_PLUGIN_API.md §16.
  final idPattern = RegExp(r'^[a-z][a-z0-9_]{1,64}$');
  final ids = <String>[];
  for (final value in raw) {
    if (value is! String || !idPattern.hasMatch(value)) {
      throw StateError('Invalid plugin id in ${file.path}: $value');
    }
    ids.add(value);
  }
  return ids;
}

final RegExp _fileIgnore = RegExp(r'//\s*ignore_for_file:\s*no_app_id\b');
final RegExp _lineAllow = RegExp(r'//\s*no-app-id:allow\b');

// App-specific branches are the other half of the anti-pattern: a central
// `if (appId == '<literal>')` is just as hard-coded as the ID itself, even if
// the ID is new and not yet in the fixture.
final RegExp _literalCompare = RegExp(
  r'''(?:app_?[Ii]d|plugin_?[Ii]d)\s*(?:==|!=)\s*['"]([^'"]+)['"]''',
  caseSensitive: false,
);
final RegExp _prefixCompare = RegExp(
  r'''(?:app_?[Ii]d|plugin_?[Ii]d)\s*\.\s*startsWith\s*\(\s*['"]([^'"]+)['"]''',
  caseSensitive: false,
);

/// Build a whole-token matcher for a known ID so generic words (e.g. a field
/// named `notify`) do not trip the guard, while `'agent_mail'` does.
RegExp _idMatcher(String id) {
  final escaped = RegExp.escape(id);
  return RegExp('(^|[^A-Za-z0-9_])$escaped([^A-Za-z0-9_]|\$)');
}

/// Scan [target] recursively for hardcoded app IDs and app-specific branches.
///
/// Only files with an extension in [extensions] are inspected, so backend
/// manifests and fixtures are free to name plugins. Comment-only lines are
/// ignored: real plugin ids are ordinary words too (`notify`, `answer`,
/// `terminal`), so scanning prose would bury genuine violations in false
/// positives. A file may opt out with `// ignore_for_file: no_app_id`; a
/// single line may opt out with `// no-app-id:allow` (both are explicit and
/// reviewable).
List<AppIdViolation> scanForAppIds({
  required Directory target,
  required Iterable<String> knownAppIds,
  List<String> extensions = const ['.dart'],
}) {
  if (!target.existsSync()) {
    throw StateError('Scan target does not exist: ${target.path}');
  }

  final ids = knownAppIds.toList();
  final idMatchers = <(String, RegExp)>[
    for (final id in ids) (id, _idMatcher(id)),
  ];
  final violations = <AppIdViolation>[];

  for (final entity in target.listSync(recursive: true)) {
    if (entity is! File) continue;
    if (!extensions.any(entity.path.endsWith)) continue;

    final lines = entity.readAsLinesSync();
    if (lines.any(_fileIgnore.hasMatch)) continue;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (_lineAllow.hasMatch(line)) continue;
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('//') ||
          trimmed.startsWith('/*') ||
          trimmed.startsWith('*')) {
        continue;
      }
      final lineNumber = i + 1;

      for (final (id, matcher) in idMatchers) {
        if (matcher.hasMatch(line)) {
          violations.add(
            AppIdViolation(
              file: entity.path,
              line: lineNumber,
              rule: 'hardcoded_id',
              detail: 'central code references plugin id "$id"',
            ),
          );
        }
      }

      for (final match in _literalCompare.allMatches(line)) {
        violations.add(
          AppIdViolation(
            file: entity.path,
            line: lineNumber,
            rule: 'app_specific_branch',
            detail:
                'app/plugin id compared to literal "${match.group(1)}"',
          ),
        );
      }
      for (final match in _prefixCompare.allMatches(line)) {
        violations.add(
          AppIdViolation(
            file: entity.path,
            line: lineNumber,
            rule: 'app_specific_branch',
            detail:
                'app/plugin id prefix-checked against "${match.group(1)}"',
          ),
        );
      }
    }
  }

  violations.sort((a, b) {
    final byFile = a.file.compareTo(b.file);
    return byFile != 0 ? byFile : a.line.compareTo(b.line);
  });
  return violations;
}
