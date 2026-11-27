import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/no_app_ids.dart';
import 'src/frontend_routes.dart';
import 'src/route_coverage.dart';

void main() {
  late Directory root;
  File baselineFile() => File(
        '${root.path}${Platform.pathSeparator}test'
        '${Platform.pathSeparator}fixtures'
        '${Platform.pathSeparator}openapi_baseline.json',
      );

  setUp(() {
    root = findPackageRoot(Directory.current);
  });

  test('the source scan sees the real typed services, including new ones', () {
    final routes = frontendRoutesFromSource(root);
    expect(routes, isNotEmpty);
    expect(
      routes.map((r) => r.source),
      contains('capability_service.dart'),
      reason: 'a service added by another area must be covered by the guard',
    );
  });

  test('every route the current services call exists in the backend baseline', () {
    final baseline = ContractBaseline.load(baselineFile());
    final routes = frontendRoutesFromSource(root);

    final uncovered = routes
        .where((route) =>
            !baseline.backendRoutes.any((b) => routeMatches(route, b)))
        .toList();

    expect(
      uncovered,
      isEmpty,
      reason: 'Typed services call routes absent from the recorded backend:\n'
          '${uncovered.join('\n')}\n'
          'Regenerate with: python3 tool/contract_baseline.py generate '
          '--backend DIR',
    );
  });

  test('a new service route with no backend counterpart fails loudly', () {
    // Simulate another area adding a typed service that calls a route the
    // backend baseline does not know about. The guard must name it rather than
    // silently passing against the stale snapshot.
    final temp = Directory.systemTemp.createTempSync('frontend_route_drift_');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final serviceDir = Directory(
      '${temp.path}${Platform.pathSeparator}lib'
      '${Platform.pathSeparator}services'
      '${Platform.pathSeparator}api_service',
    )..createSync(recursive: true);
    File(
      '${serviceDir.path}${Platform.pathSeparator}imaginary_service.dart',
    ).writeAsStringSync(
      "Future<void> load() => _client.getList('/not/a/backend/route');",
    );

    final baseline = ContractBaseline.load(baselineFile());
    final drift = frontendRoutesFromSource(temp).where(
      (route) => !baseline.backendRoutes.any((b) => routeMatches(route, b)),
    );

    expect(drift, hasLength(1));
    expect(drift.single.method, 'GET');
    expect(drift.single.path, '/not/a/backend/route');
    expect(drift.single.source, 'imaginary_service.dart');
  });

  test('a missing service directory fails loudly instead of passing vacuously', () {
    final temp = Directory.systemTemp.createTempSync('no_services_');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    expect(
      () => frontendRoutesFromSource(temp),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('Typed service directory does not exist'),
      )),
    );
  });
}
