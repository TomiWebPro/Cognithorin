import 'dart:io';

import 'route_coverage.dart';

/// ApiClient verbs and the HTTP method each one performs.
const Map<String, String> verbMethods = {
  'get': 'GET',
  'getList': 'GET',
  'post': 'POST',
  'postRaw': 'POST',
  'put': 'PUT',
  'delete': 'DELETE',
  'patch': 'PATCH',
};

final RegExp _verbCall = RegExp(
  r'''_client\s*\.\s*(getList|postRaw|get|post|put|delete|patch)\s*\(\s*'''
  r'''(?:'(?<single>/[^']+)'|"(?<double>/[^"]+)"|(?<var>[A-Za-z_]\w*))''',
);

final RegExp _varAssign = RegExp(
  r"(?:(?:final|var)\s+)?(?<var>[A-Za-z_]\w*)\s*=\s*(?<expr>[^;]+);",
);

final RegExp _pathLiteral = RegExp(r"""['"](/[A-Za-z0-9_$/{}.?=&%\-]+)['"]""");

/// Collapse a path to the same wildcard form used by the committed baseline.
String normaliseRoutePath(String path) => '/${segments(path).join('/')}';

/// The routes actually called by the typed services in `lib/services/api_service`
/// *right now*, derived from source rather than from the committed snapshot.
///
/// The versioned baseline is recorded from a backend at one commit; it cannot
/// know about a service added afterwards. Scanning the real service sources in
/// the contract test is what makes a newly introduced (or drifted) route fail
/// loudly in CI, even when no live backend is available there.
List<RouteRef> frontendRoutesFromSource(Directory root) {
  final dir = Directory(
    '${root.path}${Platform.pathSeparator}lib'
    '${Platform.pathSeparator}services'
    '${Platform.pathSeparator}api_service',
  );
  if (!dir.existsSync()) {
    throw StateError('Typed service directory does not exist: ${dir.path}');
  }

  final files = dir
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith('_service.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  final routes = <RouteRef>[];
  final seen = <String>{};

  for (final file in files) {
    final text = file.readAsStringSync();
    final service = file.uri.pathSegments.last;

    // Resolve local variables that hold a path literal or a ternary of
    // literals (e.g. `final path = all ? '/apps/all' : '/apps';`).
    final varPaths = <String, List<String>>{};
    for (final match in _varAssign.allMatches(text)) {
      final name = match.namedGroup('var');
      if (name == null) continue;
      final literals = _pathLiteral
          .allMatches(match.namedGroup('expr') ?? '')
          .map((m) => m.group(1)!)
          .toList();
      if (literals.isNotEmpty) {
        (varPaths[name] ??= <String>[]).addAll(literals);
      }
    }

    for (final match in _verbCall.allMatches(text)) {
      final method = verbMethods[match.group(1)!];
      if (method == null) continue;
      final literal = match.namedGroup('single') ?? match.namedGroup('double');
      final candidates = <String>[];
      if (literal != null) {
        candidates.add(literal);
      } else {
        final name = match.namedGroup('var');
        if (name != null) candidates.addAll(varPaths[name] ?? const <String>[]);
      }

      for (final candidate in candidates) {
        final path = normaliseRoutePath(candidate);
        final key = '$method $path';
        if (!seen.add(key)) continue;
        routes.add(RouteRef(method: method, path: path, source: service));
      }
    }
  }

  return routes;
}
