/// The looks a user can choose in Settings. The standard look is the default
/// and stays exactly as it was; experimental mode covers a choice while it is
/// on without changing it. These tests drive the real app root and card.
library;

import 'dart:math' as math;

import 'package:cognithor_frontend/dashboard/cast_poster.dart';
import 'package:cognithor_frontend/dashboard/look_header.dart';
import 'package:cognithor_frontend/main.dart';
import 'package:cognithor_frontend/settings/app_look_card.dart';
import 'package:cognithor_frontend/theme/app_look.dart';
import 'package:cognithor_frontend/theme/app_look_style.dart';
import 'package:cognithor_frontend/theme/experimental_mode.dart';
import 'package:cognithor_frontend/theme/look_tag.dart';
import 'package:cognithor_frontend/theme/theme.dart';
import 'package:cognithor_frontend/theme/theme_1999.dart';
import 'package:cognithor_frontend/theme/theme_apple.dart';
import 'package:cognithor_frontend/theme/theme_premium.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

const _added = [AppLook.appleDefault, AppLook.defaultPremium];

void main() {
  void resetAll() {
    AppLookChoice.instance.reset();
    ExperimentalMode.instance.reset();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    resetAll();
  });
  tearDown(resetAll);

  Future<void> pumpApp(WidgetTester tester) =>
      withFakeHttp(FakeHttp(), () async {
        await tester.pumpWidget(const MyApp());
        await pumpSettled(tester);
      });
  MaterialApp app(WidgetTester tester) =>
      tester.widget<MaterialApp>(find.byType(MaterialApp));

  Future<void> pumpCard(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: const Scaffold(body: SingleChildScrollView(child: AppLookCard())),
    ),
  );

  testWidgets('the standard look is the default and is unchanged', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(AppLookChoice.instance.value, AppLook.standard);
    for (final (theme, normal) in [
      (app(tester).theme!, AppTheme.light),
      (app(tester).darkTheme!, AppTheme.dark),
    ]) {
      expect(theme.colorScheme, normal.colorScheme);
      expect(theme.textTheme, normal.textTheme);
      expect(theme.cardTheme, normal.cardTheme);
      expect(theme.extensions, isEmpty);
    }
    final context = tester.element(find.byType(Scaffold));
    expect(LookTag.of(context), isNull);
    expect(lookHeader(context, const [(name: 'A', active: true)]), isNull);
  });

  for (final look in _added) {
    testWidgets('a saved ${look.id} look is restored on the next start', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AppLookChoice.prefKey: look.id,
      });
      await pumpApp(tester);

      expect(ExperimentalMode.instance.value, isFalse);
      expect(app(tester).theme, same(look.light));
      expect(app(tester).darkTheme, same(look.dark));
      expect(LookTag.of(tester.element(find.byType(Scaffold))), look);
    });
  }

  testWidgets('experimental mode covers the choice and gives it back', (
    tester,
  ) async {
    await pumpApp(tester);
    final before = tester.state<NavigatorState>(find.byType(Navigator).first);

    await AppLookChoice.instance.choose(AppLook.appleDefault);
    await pumpSettled(tester);
    expect(app(tester).theme, same(ThemeApple.light));

    await ExperimentalMode.instance.setEnabled(true);
    await pumpSettled(tester);
    expect(app(tester).theme, same(Theme1999.data));

    await AppLookChoice.instance.choose(AppLook.defaultPremium);
    await pumpSettled(tester);
    expect(app(tester).theme, same(Theme1999.data));

    await ExperimentalMode.instance.setEnabled(false);
    await pumpSettled(tester);
    expect(app(tester).theme, same(ThemePremium.light));
    expect(tester.state(find.byType(Navigator).first), same(before));
  });

  testWidgets('the settings card chooses a look and saves it', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpCard(tester);
    void expectChecked(AppLook chosen) {
      for (final look in AppLook.values) {
        expect(
          tester.getSemantics(find.text(look.label)),
          isSemantics(
            hasCheckedState: true,
            isChecked: look == chosen,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
          reason: look.id,
        );
      }
    }

    expectChecked(AppLook.standard);
    await tester.tap(find.text('Default Premium'));
    await tester.pumpAndSettle();

    expectChecked(AppLook.defaultPremium);
    expect(AppLookChoice.instance.value, AppLook.defaultPremium);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppLookChoice.prefKey), 'default_premium');
    expect(ExperimentalMode.instance.value, isFalse);
    semantics.dispose();
  });

  testWidgets('the card says so while experimental mode covers the choice', (
    tester,
  ) async {
    await pumpCard(tester);
    expect(find.textContaining('Experimental mode is on'), findsNothing);

    await ExperimentalMode.instance.setEnabled(true);
    await tester.pump();
    expect(find.textContaining('Experimental mode is on'), findsOneWidget);
  });

  test('a slow load does not undo a choice made meanwhile', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppLookChoice.prefKey: AppLook.defaultPremium.id,
    });
    final loading = AppLookChoice.instance.load();
    await AppLookChoice.instance.choose(AppLook.appleDefault);
    await loading;
    expect(AppLookChoice.instance.value, AppLook.appleDefault);
  });

  for (final saved in <Object>['a look that was removed', 7]) {
    test('an unusable saved look ($saved) falls back to the standard', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        AppLookChoice.prefKey: saved,
      });
      await AppLookChoice.instance.load();
      expect(AppLookChoice.instance.value, AppLook.standard);
    });
  }

  for (final look in _added) {
    for (final (mode, theme) in [('light', look.light), ('dark', look.dark)]) {
      test('text in the ${look.id} look meets 4.5:1 in $mode mode', () {
        final s = theme.colorScheme;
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
          'field text': (s.onSurface, s.surfaceContainerHighest),
          'field hint': (s.onSurfaceVariant, s.surfaceContainerHighest),
          'onPrimary': (s.onPrimary, s.primary),
          'primaryContainer': (s.onPrimaryContainer, s.primaryContainer),
          'secondaryContainer': (s.onSecondaryContainer, s.secondaryContainer),
          'tertiaryContainer': (s.onTertiaryContainer, s.tertiaryContainer),
          'errorContainer': (s.onErrorContainer, s.errorContainer),
          'snack bar': (s.onInverseSurface, s.inverseSurface),
          'snack bar action': (s.inversePrimary, s.inverseSurface),
          if (look == AppLook.appleDefault) ...{
            'filled button': (Colors.white, ThemeApple.buttonBlue),
            'grey button': (s.primary, s.secondaryContainer),
          } else ...{
            'filled button top': (Colors.white, ThemePremium.enamelTop),
            'filled button bottom': (Colors.white, ThemePremium.enamelBottom),
          },
        };
        final low = [
          for (final MapEntry(key: name, value: (text, ground)) in pairs.entries)
            if (_contrast(text, ground) < 4.5)
              '$name ${_contrast(text, ground).toStringAsFixed(2)}',
        ];
        expect(low, isEmpty);
      });
    }

    for (final width in [320.0, 390.0, 1280.0]) {
      testWidgets('the ${look.id} header fits at ${width.toInt()}px '
          'with large text', (tester) async {
        tester.view
          ..physicalSize = Size(width, 800)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: look.light,
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: 2,
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => ListView(
                  children: [
                    lookHeader(context, const [
                      (name: 'A very long agent name', active: true),
                      (name: '第二位智能体', active: false),
                      (name: 'C', active: false),
                      (name: 'D', active: false),
                    ])!,
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(CastPoster), findsNothing);
        expect(
          find.bySemanticsLabel('Agents: 1 of 4 active'),
          findsOneWidget,
        );
        semantics.dispose();
      });
    }
  }
}
