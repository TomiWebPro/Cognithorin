/// Experimental mode is off by default, and the 1999 look exists only while it
/// is on. These tests drive the real app root and the real settings card.
library;

import 'dart:math' as math;

import 'package:cognithor_frontend/dashboard/cast_poster.dart';
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/settings/experimental_mode_card.dart';
import 'package:cognithor_frontend/theme/experimental_mode.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:cognithor_frontend/theme/theme_1999.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ExperimentalMode.instance.reset();
  });
  tearDown(ExperimentalMode.instance.reset);

  Future<void> pumpApp(WidgetTester tester) =>
      withFakeHttp(FakeHttp(), () async {
        await tester.pumpWidget(const MyApp());
        await pumpSettled(tester);
      });
  MaterialApp app(WidgetTester tester) =>
      tester.widget<MaterialApp>(find.byType(MaterialApp));
  bool filmEnabled(WidgetTester tester) =>
      tester.widget<FilmLayer1999>(find.byType(FilmLayer1999)).enabled;

  void expectNormalThemes(WidgetTester tester) {
    for (final (theme, normal) in [
      (app(tester).theme!, AppTheme.light),
      (app(tester).darkTheme!, AppTheme.dark),
    ]) {
      expect(theme.colorScheme, normal.colorScheme);
      expect(theme.textTheme, normal.textTheme);
      expect(theme.cardTheme, normal.cardTheme);
      expect(theme.extensions, isEmpty);
    }
  }

  testWidgets('is off by default and leaves the normal themes in place', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(ExperimentalMode.instance.value, isFalse);
    expectNormalThemes(tester);
    expect(filmEnabled(tester), isFalse);
    expect(Theme1999.isActive(tester.element(find.byType(Scaffold))), isFalse);
  });

  testWidgets('a saved choice is restored on the next start', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      ExperimentalMode.prefKey: true,
    });
    await pumpApp(tester);

    expect(app(tester).theme, same(Theme1999.data));
    expect(app(tester).darkTheme, same(Theme1999.data));
    expect(filmEnabled(tester), isTrue);
    expect(Theme1999.isActive(tester.element(find.byType(Scaffold))), isTrue);
  });

  testWidgets('switching keeps the open screen and its state', (tester) async {
    await pumpApp(tester);
    final before = tester.state<NavigatorState>(find.byType(Navigator).first);

    await ExperimentalMode.instance.setEnabled(true);
    await pumpSettled(tester);
    expect(app(tester).theme, same(Theme1999.data));
    expect(tester.state(find.byType(Navigator).first), same(before));

    await ExperimentalMode.instance.setEnabled(false);
    await pumpSettled(tester);
    expectNormalThemes(tester);
    expect(tester.state(find.byType(Navigator).first), same(before));
  });

  testWidgets('the settings switch turns the mode on and saves it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: ExperimentalModeCard()),
      ),
    );
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(ExperimentalMode.instance.value, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(ExperimentalMode.prefKey), isTrue);
  });

  test('a slow load does not undo a choice made meanwhile', () async {
    final loading = ExperimentalMode.instance.load();
    await ExperimentalMode.instance.setEnabled(true);
    await loading;
    expect(ExperimentalMode.instance.value, isTrue);
  });

  test(
    'a saved value of the wrong type falls back to the normal look',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        ExperimentalMode.prefKey: 'yes',
      });
      await ExperimentalMode.instance.load();
      expect(ExperimentalMode.instance.value, isFalse);
    },
  );

  test('text in the 1999 look meets the 4.5:1 contrast minimum', () {
    final s = Theme1999.data.colorScheme;
    final pairs = <String, (Color, Color)>{
      for (final (name, ground) in [
        ('surface', s.surface),
        ('card', s.surfaceContainerLow),
        ('raised', s.surfaceContainer),
        ('dialog', s.surfaceContainerHigh),
      ]) ...{
        'onSurface on $name': (s.onSurface, ground),
        'onSurfaceVariant on $name': (s.onSurfaceVariant, ground),
        'primary on $name': (s.primary, ground),
        'secondary on $name': (s.secondary, ground),
        'tertiary on $name': (s.tertiary, ground),
        'error on $name': (s.error, ground),
      },
      'filled button': (const Color(0xFFFBF8F2), Theme1999.rust),
      'onPrimary': (s.onPrimary, s.primary),
      'primaryContainer': (s.onPrimaryContainer, s.primaryContainer),
      'secondaryContainer': (s.onSecondaryContainer, s.secondaryContainer),
      'tertiaryContainer': (s.onTertiaryContainer, s.tertiaryContainer),
      'errorContainer': (s.onErrorContainer, s.errorContainer),
      'snack bar': (s.onInverseSurface, s.inverseSurface),
      'snack bar action': (s.inversePrimary, s.inverseSurface),
    };
    for (final MapEntry(key: name, value: (text, ground)) in pairs.entries) {
      expect(_contrast(text, ground), greaterThanOrEqualTo(4.5), reason: name);
    }
  });

  for (final width in [320.0, 390.0, 1280.0]) {
    testWidgets('the poster fits at ${width.toInt()}px with large text', (
      tester,
    ) async {
      tester.view
        ..physicalSize = Size(width, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: Theme1999.data,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 2,
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              children: const [
                CastPoster(
                  names: ['A very long agent name', '第二位智能体', 'C', 'D'],
                  active: 0,
                ),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.bySemanticsLabel('Agents: 4 on the bill, none active'),
        findsOneWidget,
      );
      semantics.dispose();
    });
  }
}
