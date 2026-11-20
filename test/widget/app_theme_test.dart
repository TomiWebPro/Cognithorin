/// Locks the app chrome configured in `lib/main.dart`. No existing test
/// asserted the MaterialApp title/banner, the seeded light/dark ColorSchemes,
/// the shared card / app-bar / text theming, or that ThemeMode.system is used.
/// Configuration is asserted directly off the MaterialApp widget (no brittle
/// snapshots), plus one resolved-theme check that flips the test platform's
/// brightness. A cold start needs no HTTP and only the in-memory prefs store.
library;

import 'package:cognithor_frontend/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;

  setUp(() {
    fake = FakeHttp();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<MaterialApp> pumpApp(WidgetTester tester) async {
    await withFakeHttp(fake, () async {
      await tester.pumpWidget(const MyApp());
      await pumpSettled(tester);
    });
    return tester.widget<MaterialApp>(find.byType(MaterialApp));
  }

  void expectCardTheme(ThemeData theme, double sideAlpha) {
    final card = theme.cardTheme;
    expect(card.elevation, 0);
    expect(card.clipBehavior, Clip.antiAlias);
    final shape = card.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, isA<BorderRadius>());
    expect((shape.borderRadius as BorderRadius).topLeft.x, 16);
    expect(
      shape.side.color,
      Colors.deepPurple.withValues(alpha: sideAlpha),
    );
  }

  void expectSharedTextAndAppBar(ThemeData theme) {
    expect(theme.appBarTheme.centerTitle, isFalse);
    expect(theme.appBarTheme.elevation, 0);
    expect(theme.appBarTheme.scrolledUnderElevation, 1);

    final text = theme.textTheme;
    expect(text.titleLarge!.fontWeight, FontWeight.w600);
    expect(text.titleLarge!.letterSpacing, -0.3);
    expect(text.titleMedium!.fontWeight, FontWeight.w600);
    expect(text.titleMedium!.letterSpacing, -0.2);
    expect(text.titleSmall!.fontWeight, FontWeight.w600);
    expect(text.titleSmall!.letterSpacing, -0.1);
    expect(text.bodyLarge!.letterSpacing, 0);
    expect(text.bodyMedium!.letterSpacing, 0);
    expect(text.labelSmall!.fontWeight, FontWeight.w500);
    expect(text.labelSmall!.letterSpacing, 0.3);
  }

  testWidgets('MaterialApp sets the title, hides the banner and follows '
      'system brightness', (tester) async {
    final app = await pumpApp(tester);

    expect(app.title, 'Cognithor');
    expect(app.debugShowCheckedModeBanner, isFalse);
    expect(app.themeMode, ThemeMode.system);
    expect(app.theme, isNotNull);
    expect(app.darkTheme, isNotNull);
  });

  testWidgets('light and dark themes are seeded from deepPurple with the '
      'matching brightness', (tester) async {
    final app = await pumpApp(tester);

    final light = app.theme!;
    final dark = app.darkTheme!;
    expect(light.useMaterial3, isTrue);
    expect(
      light.colorScheme,
      ColorScheme.fromSeed(
        seedColor: Colors.deepPurple,
        brightness: Brightness.light,
      ),
    );
    expect(dark.useMaterial3, isTrue);
    expect(
      dark.colorScheme,
      ColorScheme.fromSeed(
        seedColor: Colors.deepPurple,
        brightness: Brightness.dark,
      ),
    );
  });

  testWidgets('card theme uses a 16px radius and a brightness-scaled border '
      'in both modes', (tester) async {
    final app = await pumpApp(tester);

    expectCardTheme(app.theme!, 0.08);
    expectCardTheme(app.darkTheme!, 0.15);
  });

  testWidgets('app-bar and text theme metrics are identical in both modes',
      (tester) async {
    final app = await pumpApp(tester);

    expectSharedTextAndAppBar(app.theme!);
    expectSharedTextAndAppBar(app.darkTheme!);
  });

  Future<ThemeData> resolvedTheme(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    addTearDown(
        () => tester.platformDispatcher.clearPlatformBrightnessTestValue());
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    await pumpApp(tester);
    return Theme.of(
      tester.element(
        find.descendant(
          of: find.byType(MaterialApp),
          matching: find.byType(Navigator),
        ).first,
      ),
    );
  }

  testWidgets('system dark brightness selects the dark seeded theme',
      (tester) async {
    final resolved = await resolvedTheme(tester, Brightness.dark);

    expect(resolved.brightness, Brightness.dark);
    expect(
      resolved.colorScheme,
      ColorScheme.fromSeed(
        seedColor: Colors.deepPurple,
        brightness: Brightness.dark,
      ),
    );
  });

  testWidgets('system light brightness selects the light seeded theme',
      (tester) async {
    final resolved = await resolvedTheme(tester, Brightness.light);

    expect(resolved.brightness, Brightness.light);
    expect(
      resolved.colorScheme,
      ColorScheme.fromSeed(
        seedColor: Colors.deepPurple,
        brightness: Brightness.light,
      ),
    );
  });
}
