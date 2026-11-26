import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/no_app_ids.dart';
import 'src/route_coverage.dart';

void main() {
  File baselineFile() {
    final root = findPackageRoot(Directory.current);
    return File(
      '${root.path}${Platform.pathSeparator}test'
      '${Platform.pathSeparator}fixtures'
      '${Platform.pathSeparator}openapi_baseline.json',
    );
  }

  group('versioned OpenAPI route baseline', () {
    test('is present, shaped and records the backend commit', () {
      final baseline = ContractBaseline.load(baselineFile());

      expect(baseline.schemaVersion, 1);
      expect(baseline.backendCommit, matches(RegExp(r'^[0-9a-f]{7,40}$')));
      expect(baseline.generatedAt, isNotEmpty);
      expect(baseline.openapiPathCount, greaterThan(0));
      expect(baseline.backendRoutes, isNotEmpty);
      expect(baseline.backendRouteCount, baseline.backendRoutes.length);
      expect(baseline.frontendRoutes, isNotEmpty);
      expect(baseline.frontendRouteCount, baseline.frontendRoutes.length);
      expect(baseline.serviceFiles, isNotEmpty);
      expect(
        baseline.serviceFiles,
        everyElement(endsWith('_service.dart')),
      );
    });

    test('every route the typed services call exists in the backend', () {
      final uncovered = uncoveredRoutes(ContractBaseline.load(baselineFile()));
      expect(
        uncovered,
        isEmpty,
        reason: 'Frontend routes missing from the backend OpenAPI table:\n'
            '${uncovered.join('\n')}\n'
            'Regenerate with: python3 tool/contract_baseline.py generate '
            '--backend DIR',
      );
    });

    test('a backend route removed from the baseline fails loudly', () {
      final file = baselineFile();
      final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final original = ContractBaseline.fromJson(decoded);

      // Remove the backend routes that serve the first frontend route.
      final target = original.frontendRoutes.first;
      final backendRoutes = (decoded['backend_routes'] as List)
          .where((entry) {
            final map = entry as Map<String, dynamic>;
            final candidate = RouteRef(
              method: map['method'] as String,
              path: map['path'] as String,
            );
            return !routeMatches(target, candidate);
          })
          .toList();
      decoded['backend_routes'] = backendRoutes;

      final drifted = ContractBaseline.fromJson(decoded);
      final uncovered = uncoveredRoutes(drifted);
      expect(uncovered, isNotEmpty);
      expect(uncovered.first, target);
    });
  });

  group('route matcher', () {
    test('path parameters match regardless of their names', () {
      expect(
        routeMatches(
          const RouteRef(method: 'GET', path: '/agents/{}/notes'),
          const RouteRef(method: 'GET', path: '/agents/{agent_id}/notes'),
        ),
        isTrue,
      );
    });

    test('literal and parameter segments match in either direction', () {
      expect(
        routeMatches(
          const RouteRef(method: 'GET', path: '/apps/all'),
          const RouteRef(method: 'GET', path: '/apps/{app_id}'),
        ),
        isTrue,
      );
      expect(
        routeMatches(
          const RouteRef(method: 'GET', path: '/apps/{app_id}'),
          const RouteRef(method: 'GET', path: '/apps/all'),
        ),
        isTrue,
      );
    });

    test('method, literal and segment-count mismatches do not match', () {
      const backend = RouteRef(method: 'GET', path: '/agents/{agent_id}/notes');
      expect(
        routeMatches(
          const RouteRef(method: 'GET', path: '/agents/{}/notes'),
          backend,
        ),
        isTrue,
      );
      expect(
        routeMatches(
          const RouteRef(method: 'POST', path: '/agents/{}/notes'),
          backend,
        ),
        isFalse,
      );
      expect(
        routeMatches(
          const RouteRef(method: 'GET', path: '/agents/{}/diary'),
          backend,
        ),
        isFalse,
      );
      expect(
        routeMatches(const RouteRef(method: 'GET', path: '/agents'), backend),
        isFalse,
      );
    });
  });
}
