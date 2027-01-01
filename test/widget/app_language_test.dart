/// The app follows the system's language, falls back to English, and lets the
/// user choose in Settings. The source checks at the end keep every text in
/// `tr` translated, so an untranslated one cannot slip into a release.
library;

import 'dart:io';

import 'package:cognithor_frontend/l10n/app_language.dart';
import 'package:cognithor_frontend/l10n/l10n.dart' show tr;
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/reuseable_widgets/loading_state.dart';
import 'package:cognithor_frontend/settings/app_language_card.dart';
import 'package:cognithor_frontend/theme/app_time_format.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

const _title = {
  AppLanguage.english: 'Connect to your backend',
  AppLanguage.chinese: '连接你的后端',
  AppLanguage.german: 'Mit Ihrem Backend verbinden',
  AppLanguage.japanese: 'バックエンドに接続',
};

void main() {
  final choice = AppLanguageChoice.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    choice.reset();
  });
  tearDown(choice.reset);

  Future<void> pumpApp(WidgetTester tester, {List<Locale>? system}) {
    if (system != null) {
      tester.platformDispatcher.localesTestValue = system;
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    }
    return withFakeHttp(FakeHttp(), () async {
      await tester.pumpWidget(const MyApp());
      await pumpSettled(tester);
    });
  }

  Locale? locale(WidgetTester tester) =>
      tester.widget<MaterialApp>(find.byType(MaterialApp)).locale;

  for (final (name, system, expected) in [
    ('English', [const Locale('en', 'GB')], AppLanguage.english),
    ('Chinese', [const Locale('zh', 'CN')], AppLanguage.chinese),
    ('German', [const Locale('de', 'AT')], AppLanguage.german),
    ('Japanese', [const Locale('ja', 'JP')], AppLanguage.japanese),
    ('an unsupported language', [const Locale('fr')], AppLanguage.english),
    (
      'an unsupported language before Japanese',
      [const Locale('fr'), const Locale('ja')],
      AppLanguage.japanese,
    ),
  ]) {
    testWidgets('a system set to $name', (tester) async {
      await pumpApp(tester, system: system);

      expect(find.text(_title[expected]!), findsOneWidget);
      expect(locale(tester), expected.locale);
    });
  }

  testWidgets('a change of the system language applies while running', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.text(_title[AppLanguage.english]!), findsOneWidget);

    tester.platformDispatcher.localesTestValue = const [Locale('de')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpSettled(tester);

    expect(find.text(_title[AppLanguage.german]!), findsOneWidget);
  });

  testWidgets('a choice applies everywhere and keeps the open screen', (
    tester,
  ) async {
    await pumpApp(tester);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push<void>(
          MaterialPageRoute(
            // Constant widgets are the ones an ordinary rebuild would skip.
            builder: (_) => const Scaffold(
              body: Column(
                children: [
                  AppLanguageCard(),
                  SizedBox(height: 80, child: LoadingState()),
                ],
              ),
            ),
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final semantics = tester.ensureSemantics();
    expect(find.text('Language'), findsOneWidget);
    expect(find.bySemanticsLabel('Loading…'), findsOneWidget);

    await tester.tap(find.text('日本語'));
    await tester.pump();
    await tester.pump();

    expect(find.text('言語'), findsOneWidget);
    expect(find.bySemanticsLabel('読み込み中…'), findsOneWidget);
    expect(locale(tester), const Locale('ja'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppLanguageChoice.prefKey), 'ja');

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(_title[AppLanguage.japanese]!), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a saved choice wins over the system until it is given back', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppLanguageChoice.prefKey: 'zh',
    });
    await pumpApp(tester, system: const [Locale('de')]);
    expect(find.text(_title[AppLanguage.chinese]!), findsOneWidget);

    await choice.choose(null);
    await tester.pump();
    expect(find.text(_title[AppLanguage.german]!), findsOneWidget);

    choice.reset();
    await choice.load();
    expect(choice.chosen, isNull);
  });

  test('an unknown saved value follows the system', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppLanguageChoice.prefKey: 7,
    });
    await choice.load();
    expect(choice.chosen, isNull);
    expect(choice.current, AppLanguage.english);
  });

  test('tr fills in values and picks the word for the count', () async {
    expect(tr('{0} ({1} models)', ['openai', 1]), 'openai (1 models)');
    expect(tr('No such {0} text', [null]), 'No such null text');
    // Values are shown as they are, even when they look like a placeholder.
    expect(tr('Failed: {0}', ['{0} {1}']), 'Failed: {0} {1}');

    await choice.choose(AppLanguage.german);
    expect(tr('{0} ({1} models)', ['openai', 1]), 'openai (1 Modell)');
    expect(tr('{0} ({1} models)', ['openai', 2]), 'openai (2 Modelle)');
    expect(tr('Text without a translation'), 'Text without a translation');
  });

  test('server times are written the way each language writes dates', () async {
    const raw = '2026-03-09T08:05:00+00:00';
    for (final (language, expected) in [
      (AppLanguage.english, '09 Mar 2026, 08:05:00 UTC'),
      (AppLanguage.chinese, '2026年3月9日 08:05:00 UTC'),
      (AppLanguage.german, '9. März 2026, 08:05:00 UTC'),
      (AppLanguage.japanese, '2026年3月9日 08:05:00 UTC'),
    ]) {
      await choice.choose(language);
      expect(AppTimeFormat.serverTime(raw), expected);
    }
  });

  group('translations', () {
    late final source = _Source.read();
    final tables = {
      for (final language in AppLanguage.values)
        if (language != AppLanguage.english)
          language.nativeName: language.translations,
    };

    test('every text in tr has one in every language', () {
      expect(source.texts.length, greaterThan(900));
      for (final MapEntry(key: name, value: table) in tables.entries) {
        expect(
          source.texts.where((text) => !table.containsKey(text)),
          isEmpty,
          reason: 'missing in $name',
        );
      }
    });

    test('no translation is left over', () {
      final english = tables.values.first.keys.toSet();
      for (final MapEntry(key: name, value: table) in tables.entries) {
        expect(table.keys.toSet(), english, reason: name);
      }
      expect(
        english.difference({...source.texts, ...source.literals}),
        isEmpty,
      );
    });

    test('translations use the same values as the English text', () {
      Set<String> values(String text) => {
        for (final match in RegExp(r'\{(\d+)[|}]').allMatches(text)) match[1]!,
      };
      for (final MapEntry(key: name, value: table) in tables.entries) {
        for (final MapEntry(key: english, value: text) in table.entries) {
          expect(text.trim(), isNotEmpty, reason: '$name: $english');
          expect(values(text), values(english), reason: '$name: $english');
        }
      }
    });

    test('translating a text twice changes nothing', () {
      // Shared widgets translate their labels, and callers may have done so.
      for (final MapEntry(key: name, value: table) in tables.entries) {
        for (final text in table.values) {
          expect(table[text] ?? text, text, reason: name);
        }
      }
    });
  });
}

/// The texts the app's source passes to `tr`, and all its other literals.
class _Source {
  _Source(this.texts, this.literals);

  final Set<String> texts;
  final Set<String> literals;

  static const _literal = r"""(?:'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")""";

  static _Source read() {
    final call = RegExp('\\btr\\(\\s*((?:$_literal\\s*)+)');
    final literal = RegExp(_literal);
    final comment = RegExp(r'^\s*//.*$', multiLine: true);
    final texts = <String>{};
    final literals = <String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      final path = file.path.replaceAll(r'\', '/');
      if (file is! File || !path.endsWith('.dart')) continue;
      if (path.startsWith('lib/l10n/')) continue;
      final code = file.readAsStringSync().replaceAll(comment, '');
      for (final match in call.allMatches(code)) {
        final parts = literal.allMatches(match[1]!).map((m) => m[0]!);
        for (final part in parts) {
          expect(
            RegExp(r'(?<!\\)\$').hasMatch(part),
            isFalse,
            reason: '$path: pass values to tr as arguments: $part',
          );
        }
        texts.add(parts.map(_value).join());
      }
      literals.addAll(literal.allMatches(code).map((m) => _value(m[0]!)));
    }
    return _Source(texts, literals);
  }

  static String _value(String literal) => literal
      .substring(1, literal.length - 1)
      .replaceAllMapped(
        RegExp(r'\\(.)'),
        (match) => match[1] == 'n' ? '\n' : match[1]!,
      );
}
