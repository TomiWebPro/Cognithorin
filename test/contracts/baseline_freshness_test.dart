import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/no_app_ids.dart';
import 'src/frontend_routes.dart';
import 'src/route_coverage.dart';

/// Differences between the committed baseline's frontend snapshot and the
/// routes the typed services call right now. An empty list means fresh.
///
/// This is deliberately separate from [uncoveredRoutes]: a route can be valid
/// against the backend yet still make the *versioned snapshot* stale when a new
/// service is added without regenerating it. CI cannot reach a live backend, so
/// this comparison against the real `lib/services` sources is what makes that
/// drift fail loudly.
List<String> snapshotRouteDrift(
  ContractBaseline baseline,
  Iterable<RouteRef> sourceRoutes,
) {
  String key(RouteRef route) => '${route.method} ${route.path}';
  final recorded = baseline.frontendRoutes.map(key).toSet();
  final actual = sourceRoutes.map(key).toSet();
  return [
    for (final k in (actual.difference(recorded).toList()..sort()))
      'called by services but missing from baseline: $k',
    for (final k in (recorded.difference(actual).toList()..sort()))
      'in baseline but no longer called by services: $k',
  ];
}

/// Differences in the recorded list of typed service files. A service file with
/// no route calls would not appear in [snapshotRouteDrift], so it is checked
/// separately against the files on disk.
List<String> snapshotFileDrift(
  ContractBaseline baseline,
  Iterable<String> actualServiceFiles,
) {
  final recorded = baseline.serviceFiles.toSet();
  final actual = actualServiceFiles.toSet();
  return [
    for (final f in (actual.difference(recorded).toList()..sort()))
      'service file not in baseline: $f',
    for (final f in (recorded.difference(actual).toList()..sort()))
      'baseline lists a missing service file: $f',
  ];
}

void main() {
  late Directory root;
  File baselineFile() => File(
        '${root.path}${Platform.pathSeparator}test'
        '${Platform.pathSeparator}fixtures'
        '${Platform.pathSeparator}openapi_baseline.json',
      );

  // Match the baseline's `frontend.service_files` format: paths relative to
  // the package root (e.g. lib/services/api_service/agent_service.dart).
  const servicesRelative = 'lib/services/api_service';
  Iterable<String> serviceFilesOnDisk() => Directory(
        '${root.path}${Platform.pathSeparator}${servicesRelative.replaceAll('/', Platform.pathSeparator)}',
      )
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((name) => name.endsWith('_service.dart'))
          .map((name) => '$servicesRelative/$name');

  setUp(() {
    root = findPackageRoot(Directory.current);
  });

  test('the committed frontend route snapshot matches the real services', () {
    final baseline = ContractBaseline.load(baselineFile());
    final drift = snapshotRouteDrift(baseline, frontendRoutesFromSource(root));

    expect(
      drift,
      isEmpty,
      reason: 'The versioned baseline is stale. Regenerate it with:\n'
          '  python3 tool/contract_baseline.py generate --backend DIR\n'
          'Drift:\n${drift.join('\n')}',
    );
  });

  test('the committed service-file list matches the real service files', () {
    final baseline = ContractBaseline.load(baselineFile());
    final drift = snapshotFileDrift(baseline, serviceFilesOnDisk());

    expect(
      drift,
      isEmpty,
      reason: 'The versioned baseline service list is stale. Regenerate it '
          'with python3 tool/contract_baseline.py generate --backend DIR.\n'
          'Drift:\n${drift.join('\n')}',
    );
  });

  test('a service route added without regenerating the baseline fails loudly', () {
    // Simulate another area adding a typed service that calls a new route. The
    // snapshot guard must name it rather than silently passing against a stale
    // committed baseline. (The backend already serves it, so the existing
    // source-vs-backend test alone would not catch this.)
    final sourceRoutes = frontendRoutesFromSource(root);
    final decoded = jsonDecode(baselineFile().readAsStringSync())
        as Map<String, dynamic>;
    final frontendRoutes = decoded['frontend_routes'] as List;
    final dropped = frontendRoutes.removeLast() as Map<String, dynamic>;

    final temp = Directory.systemTemp.createTempSync('baseline_stale_');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final staleFile = File('${temp.path}${Platform.pathSeparator}baseline.json');
    staleFile.writeAsStringSync(jsonEncode(decoded));

    final drift = snapshotRouteDrift(
      ContractBaseline.load(staleFile),
      sourceRoutes,
    );

    expect(drift, hasLength(1));
    expect(
      drift.single,
      'called by services but missing from baseline: '
      '${dropped['method']} ${dropped['path']}',
    );
  });

  test('a service file removed from the baseline fails loudly', () {
    final decoded = jsonDecode(baselineFile().readAsStringSync())
        as Map<String, dynamic>;
    final frontend = decoded['frontend'] as Map<String, dynamic>;
    final removed = (frontend['service_files'] as List).removeLast() as String;

    final temp = Directory.systemTemp.createTempSync('baseline_files_stale_');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final staleFile = File('${temp.path}${Platform.pathSeparator}baseline.json');
    staleFile.writeAsStringSync(jsonEncode(decoded));

    final drift = snapshotFileDrift(
      ContractBaseline.load(staleFile),
      serviceFilesOnDisk(),
    );

    expect(drift, contains('service file not in baseline: $removed'));
  });
}
