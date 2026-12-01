import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Frontend contract tests (Issue #357).
///
/// The frontend is only a trustworthy agent observer if it reflects the real
/// backend. These tests pin the client to its audited route matrix in
/// `lib/services/api_service/api_documentation.md`:
///
/// 1. Every API path template used by `lib/services/**` must appear in the
///    documented matrix (catches client drift against new backend routes).
/// 2. When `COGNITHOR_BACKEND` points at a backend checkout, every route the
///    backend actually mounts must appear in the matrix (catches stale
///    baselines), and `tool/contract-baseline.txt` must record that backend
///    commit.
/// 3. `tool/contract-baseline.txt` must always exist so a reader can tell
///    which backend commit the matrix was last verified against.
void main() {
  group('API contract', () {
    test('client paths are covered by the documented matrix', () {
      final docPaths = _docMatrixPaths();
      expect(docPaths, isNotEmpty,
          reason: 'no matrix rows parsed from api_documentation.md');
      final uncovered = <String>[];
      for (final client in _clientPathTemplates()) {
        if (!_covers(docPaths, client)) uncovered.add(client);
      }
      expect(uncovered, isEmpty,
          reason: 'client paths missing from api_documentation.md matrix: '
              '${uncovered.join(', ')}');
    });

    test('baseline file records a backend commit', () {
      final baseline = File('tool/contract-baseline.txt');
      expect(baseline.existsSync(), isTrue,
          reason: 'tool/contract-baseline.txt missing');
      final commit = baseline.readAsStringSync().trim();
      expect(RegExp(r'^[0-9a-f]{40}$').hasMatch(commit), isTrue,
          reason: 'baseline must be a full commit hash, got "$commit"');
    });

    test('backend routes match the matrix when a checkout is provided',
        () async {
      final backendRoot = Platform.environment['COGNITHOR_BACKEND'];
      if (backendRoot == null || backendRoot.isEmpty) {
        markTestSkipped('set COGNITHOR_BACKEND to run the live-backend check');
        return;
      }
      final baseline =
          File('tool/contract-baseline.txt').readAsStringSync().trim();
      final head = await _gitHead(backendRoot);
      expect(head, equals(baseline),
          reason: 'matrix baseline $baseline != backend HEAD $head; '
              're-run the audit and refresh tool/contract-baseline.txt');
      final mounted = _scrapeBackendRoutes(Directory('$backendRoot/api_service/routers'));
      expect(mounted, isNotEmpty, reason: 'no routes scraped from backend');
      final docPaths = _docMatrixPaths();
      final missing =
          mounted.where((r) => !_covers(docPaths, r)).toList()..sort();
      expect(missing, isEmpty,
          reason: 'backend routes missing from the matrix: '
              '${missing.join(', ')}');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}

/// `| Tier | Method | Backend path | Service method |` rows.
Set<String> _docMatrixPaths() {
  final lines = File('lib/services/api_service/api_documentation.md')
      .readAsLinesSync();
  final paths = <String>{};
  final row = RegExp(r'^\|\s*\S+\s*\|\s*(GET|POST|PUT|PATCH|DELETE)\s*\|\s*`([^`]+)`');
  for (final line in lines) {
    final m = row.firstMatch(line.trim());
    if (m != null) paths.add(m.group(2)!);
  }
  return paths;
}

/// Path templates constructed in client code, normalized to `{p}` segments.
Set<String> _clientPathTemplates() {
  final out = <String>{};
  final literal = RegExp(r"""'/[^']*'""");
  final interp = RegExp(r'\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*');
  for (final entity in Directory('lib/services').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final text = entity.readAsStringSync();
    for (final m in literal.allMatches(text)) {
      final raw = m.group(0)!.substring(1, m.group(0)!.length - 1);
      // Skip regex fragments (health-probe matchers like '/+$'), not paths.
      if (RegExp(r'(?<!\{)\$(?!\{)').hasMatch(raw) ||
          raw.contains(r'\+') ||
          raw.contains(r'\\')) {
        continue;
      }
      var path = raw;
      if (path == '/' || path.startsWith('/onboarding')) continue;
      if (path.contains(' ')) continue;
      path = interp.allMatches(path).isEmpty
          ? path
          : path.replaceAll(interp, '{p}');
      if (!path.startsWith('/')) continue;
      out.add(path);
    }
  }
  // Encryption-excluded/docs-only probes that never touch the matrix.
  out.removeWhere((p) =>
      p == '/docs' ||
      p == '/docs/oauth2-redirect' ||
      p == '/openapi.json' ||
      p == '/redoc' ||
      p.startsWith('/chat/completions') ||
      p == '//health' ||
      p == '//token');
  return out;
}

/// True when [template] matches a documented path, ignoring parameter names.
bool _covers(Set<String> docPaths, String template) {
  String norm(String p) =>
      p.split('/').map((s) => s.startsWith('{') && s.endsWith('}') ? '{p}' : s).join('/');
  final want = norm(template);
  return docPaths.map(norm).contains(want);
}

/// Scrape `@router.<verb>("...")` route decorators from backend routers.
Set<String> _scrapeBackendRoutes(Directory routers) {
  final out = <String>{};
  final decl = RegExp("@router\\.(get|post|put|patch|delete)\\(\\s*[\"']([^\"']+)[\"']");
  for (final entity in routers.listSync()) {
    if (entity is! File || !entity.path.endsWith('.py')) continue;
    final text = entity.readAsStringSync();
    for (final m in decl.allMatches(text)) {
      out.add(m.group(2)!);
    }
  }
  // Base routes mounted directly in main.py.
  for (final name in ['main.py']) {
    final f = File('${routers.parent.path}/$name');
    if (!f.existsSync()) continue;
    final text = f.readAsStringSync();
    for (final m in decl.allMatches(text)) {
      out.add(m.group(2)!);
    }
  }
  return out;
}

Future<String> _gitHead(String root) async {
  final result = await Process.run('git', ['log', '-1', '--format=%H'],
      workingDirectory: root);
  return (result.stdout as String).trim();
}
