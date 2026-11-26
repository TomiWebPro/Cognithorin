import 'dart:io';

import 'src/no_app_ids.dart';

const String _usage = '''
Usage: dart run tool/check_no_app_ids.dart [options]

Fails if central lib/ Dart code hardcodes a plugin/app id or contains an
app-specific branch (e.g. `if (appId == 'agent_mail')`). Known ids come from
test/fixtures/app_ids.json; ids in fixtures and backend manifests are allowed.

Options:
  --root DIR   Package root (default: inferred from this script/cwd)
  --lib DIR    Scan target, relative to root (default: lib)
  --ids FILE   App-id fixture, relative to root
               (default: test/fixtures/app_ids.json)
  --help       Show this message
''';

void main(List<String> args) {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }

  Directory root;
  String libRelative = 'lib';
  String idsRelative = 'test/fixtures/app_ids.json';

  String? rootArg;
  for (var i = 0; i < args.length; i++) {
    final option = args[i];
    if (option != '--root' && option != '--lib' && option != '--ids') {
      stderr.writeln('Unknown option: $option');
      stderr.writeln(_usage);
      exit(2);
    }
    if (i + 1 >= args.length) {
      stderr.writeln('Missing value for $option');
      stderr.writeln(_usage);
      exit(2);
    }
    final value = args[++i];
    if (option == '--root') rootArg = value;
    if (option == '--lib') libRelative = value;
    if (option == '--ids') idsRelative = value;
  }

  try {
    root = rootArg != null
        ? Directory(rootArg).absolute
        : findPackageRoot(File.fromUri(Platform.script).parent.parent);
    final ids = loadKnownAppIds(root, relativePath: idsRelative);
    final target = Directory(
      '${root.path}${Platform.pathSeparator}'
      '${libRelative.replaceAll('/', Platform.pathSeparator)}',
    );
    final violations = scanForAppIds(target: target, knownAppIds: ids);

    stdout.writeln('Cognithorin no-app-ID guard');
    stdout.writeln('  scan: ${target.path}');
    stdout.writeln('  ids : ${ids.length} known plugin ids');

    if (violations.isEmpty) {
      stdout.writeln(
        'OK — no hardcoded app ids or app-specific branches in central code.',
      );
      return;
    }

    stderr.writeln('FAIL — ${violations.length} no-app-ID violation(s):');
    for (final violation in violations) {
      stderr.writeln('  $violation');
    }
    stderr.writeln(
      'App ids belong in tests/fixtures and backend manifests, never in lib/.',
    );
    exit(1);
  } on StateError catch (error) {
    stderr.writeln('FAIL — guard could not run: ${error.message}');
    exit(2);
  }
}
