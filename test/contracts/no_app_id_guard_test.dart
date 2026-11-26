import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/no_app_ids.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('no_app_id_guard_');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  void write(String relativePath, String contents) {
    final file = File(
      '${temp.path}${Platform.pathSeparator}'
      '${relativePath.replaceAll('/', Platform.pathSeparator)}',
    );
    file.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  List<AppIdViolation> scan([
    List<String>? ids,
    List<String> extensions = const ['.dart'],
  ]) {
    return scanForAppIds(
      target: temp,
      knownAppIds: ids ?? const ['agent_mail', 'agent_chat', 'terminal'],
      extensions: extensions,
    );
  }

  test('known-id fixture is present, non-empty and valid', () {
    final root = findPackageRoot(Directory.current);
    final ids = loadKnownAppIds(root);
    expect(ids, isNotEmpty);
    expect(ids, everyElement(matches(RegExp(r'^[a-z][a-z0-9_]{1,64}$'))));
  });

  test('fails loudly when the id fixture is missing', () {
    expect(
      () => loadKnownAppIds(temp),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('Missing app-id fixture'),
      )),
    );
  });

  test('passes a clean tree: variable comparisons are not app-specific', () {
    write(
      'lib/services/app_service.dart',
      '''
final idx = apps.indexWhere((a) => a.appId == appId);
final other = apps.indexWhere((a) => a.appId == cached.appId);
if (appId.isEmpty) return null;
return apps.firstWhere((a) => a.appId == appId).name;
''',
    );
    expect(scan(), isEmpty);
  });

  test('fails a hardcoded plugin id in central Dart code', () {
    write(
      'lib/settings/apps_tab.dart',
      "const pluginId = 'agent_mail';\n",
    );
    final violations = scan();
    expect(violations, hasLength(1));
    expect(violations.single.rule, 'hardcoded_id');
    expect(violations.single.detail, contains('agent_mail'));
    expect(violations.single.line, 1);
  });

  test('fails an app-specific branch against a string literal', () {
    write(
      'lib/settings/apps_tab.dart',
      "if (appId == 'agent_chat') {\n  return 'chat';\n}\n",
    );
    final violations = scan();
    expect(
      violations.map((v) => v.rule),
      contains('app_specific_branch'),
    );
    expect(
      violations.first.detail,
      contains('agent_chat'),
    );
  });

  test('fails a prefix check on an app id variable', () {
    write(
      'lib/services/app_service.dart',
      "if (appId.startsWith('agent_')) return true;\n",
    );
    expect(
      scan().map((v) => v.rule),
      contains('app_specific_branch'),
    );
  });

  test('ignores ids in fixtures, manifests and docs (non-Dart files)', () {
    write(
      'test/fixtures/backend/agent_mail.manifest.json',
      '{"app_id": "agent_mail", "name": "Mail"}',
    );
    write('docs/api.md', 'The `terminal` app declares a tool surface.');
    write('lib/services/app_service.dart', 'final id = appId;\n');
    expect(scan(), isEmpty);
  });

  test('does not trip on generic words that merely contain an id', () {
    write('lib/main.dart', 'notifyListeners();\n');
    expect(scan(['notify']), isEmpty);
  });

  test('honors file-level and line-level suppressions explicitly', () {
    write(
      'lib/legacy_note.dart',
      '// ignore_for_file: no_app_id\nconst id = "agent_mail";\n',
    );
    write(
      'lib/migration_note.dart',
      '// legacy id agent_mail // no-app-id:allow\nfinal id = appId;\n',
    );
    expect(scan(), isEmpty);
  });

  test('the real repository lib/ tree currently passes the guard', () {
    final root = findPackageRoot(Directory.current);
    final ids = loadKnownAppIds(root);
    final violations = scanForAppIds(
      target: Directory('${root.path}${Platform.pathSeparator}lib'),
      knownAppIds: ids,
    );
    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
