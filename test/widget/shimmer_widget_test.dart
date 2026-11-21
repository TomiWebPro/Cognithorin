import 'package:cognithor_frontend/reuseable_widgets/shimmer_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hermetic tests for the shimmer loading placeholders added in the "UX
/// overhaul" lib commit. These widgets have an infinite repeating animation,
/// so every test pumps explicit durations and never calls `pumpAndSettle`.
void main() {
  /// The shimmer's decorated box is the only Container carrying a
  /// [LinearGradient], which keeps the lookup stable regardless of the
  /// surrounding Scaffold/MaterialApp chrome.
  Finder gradientBox() => find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).gradient is LinearGradient,
      );

  LinearGradient gradientAt(WidgetTester tester, int index) {
    final boxes = tester.widgetList<Container>(gradientBox()).toList();
    return (boxes[index].decoration! as BoxDecoration).gradient! as LinearGradient;
  }

  Future<void> pumpShimmer(
    WidgetTester tester, {
    required ShimmerWidget shimmer,
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(body: Center(child: shimmer)),
    ));
  }

  group('ShimmerWidget', () {
    testWidgets('forwards width, height and radius to the decorated box',
        (tester) async {
      await pumpShimmer(
        tester,
        shimmer: const ShimmerWidget(width: 120, height: 22, borderRadius: 8),
      );

      expect(gradientBox(), findsOneWidget);
      final box = tester.widget<Container>(gradientBox());
      expect(box.constraints!.maxWidth, 120);
      expect(box.constraints!.maxHeight, 22);
      expect((box.decoration! as BoxDecoration).borderRadius,
          BorderRadius.circular(8));
      expect(tester.getSize(gradientBox()), const Size(120, 22));
    });

    testWidgets('defaults to full width and an 8px radius', (tester) async {
      await pumpShimmer(tester, shimmer: const ShimmerWidget(height: 18));

      final box = tester.widget<Container>(gradientBox());
      expect(box.constraints!.maxWidth, double.infinity);
      expect(box.constraints!.maxHeight, 18);
      expect((box.decoration! as BoxDecoration).borderRadius,
          BorderRadius.circular(8));
    });

    testWidgets('uses the light grey gradient trio in a light theme',
        (tester) async {
      await pumpShimmer(
        tester,
        shimmer: const ShimmerWidget(height: 18),
        brightness: Brightness.light,
      );

      final gradient = gradientAt(tester, 0);
      // fe-ux overhauled the theme: the shimmer derives both stops from the
      // ambient color scheme (surface roles) instead of hardcoded grey shades.
      final scheme = ThemeData(brightness: Brightness.light).colorScheme;
      expect(gradient.colors, [
        scheme.surfaceContainerHigh,
        scheme.surfaceContainerLowest,
        scheme.surfaceContainerHigh,
      ]);
      expect(gradient.begin, Alignment.centerLeft);
      expect(gradient.end, Alignment.centerRight);
    });

    testWidgets('uses the dark grey gradient trio in a dark theme',
        (tester) async {
      await pumpShimmer(
        tester,
        shimmer: const ShimmerWidget(height: 18),
        brightness: Brightness.dark,
      );

      final gradient = gradientAt(tester, 0);
      // fe-ux overhauled the theme: dark stops come from surface roles, not
      // hardcoded grey shades.
      final scheme = ThemeData(brightness: Brightness.dark).colorScheme;
      expect(gradient.colors, [
        scheme.surfaceContainerLow,
        scheme.surfaceContainerHighest,
        scheme.surfaceContainerLow,
      ]);
    });

    testWidgets('keeps animated gradient stops clamped and ordered',
        (tester) async {
      await pumpShimmer(tester, shimmer: const ShimmerWidget(height: 18));

      final initial = gradientAt(tester, 0).stops!;
      expect(initial, hasLength(3));
      for (final stop in initial) {
        expect(stop, inInclusiveRange(0.0, 1.0));
      }
      expect(initial[0] <= initial[1] && initial[1] <= initial[2], isTrue);

      await tester.pump(const Duration(milliseconds: 700));

      final advanced = gradientAt(tester, 0).stops!;
      expect(advanced, isNot(initial));
      for (final stop in advanced) {
        expect(stop, inInclusiveRange(0.0, 1.0));
      }
      expect(advanced[0] <= advanced[1] && advanced[1] <= advanced[2], isTrue);
    });

    testWidgets('disposes its animation controller cleanly', (tester) async {
      await pumpShimmer(tester, shimmer: const ShimmerWidget(height: 18));
      expect(find.byType(ShimmerWidget), findsOneWidget);

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();

      expect(find.byType(ShimmerWidget), findsNothing);
    });
  });

  group('DashboardShimmer', () {
    testWidgets('renders four scrollable skeleton cards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: DashboardShimmer())),
      );

      // Each card holds 13 shimmer bars; four cards => 52 bars and 4 dividers.
      final list = tester.widget<ListView>(find.byType(ListView));
      expect(
        (list.childrenDelegate as SliverChildBuilderDelegate).childCount,
        4,
      );
      expect(find.byType(Card), findsNWidgets(4));
      expect(find.byType(Divider), findsNWidgets(4));
      expect(find.byType(ShimmerWidget), findsNWidgets(52));
    });
  });

  group('SettingsShimmer', () {
    testWidgets('renders one header bar and five content bars', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsShimmer())),
      );

      expect(find.byType(ShimmerWidget), findsNWidgets(6));
      final heights = tester.widgetList<ShimmerWidget>(find.byType(ShimmerWidget))
          .map((w) => w.height)
          .toList();
      expect(heights, [14, 60, 60, 60, 60, 60]);

      final padding = tester.widget<Padding>(find.byWidgetPredicate(
        (w) => w is Padding && w.child is Column,
      ));
      expect(padding.padding, EdgeInsets.all(16));
    });
  });
}
