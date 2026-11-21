import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:cognithor_frontend/settings/provider_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Hand fake so every test stays hermetic — the form only ever calls
/// [ProviderService.createProvider], and the real client/HTTP stack is unused.
class RecordingProviderService extends ProviderService {
  RecordingProviderService() : super(ApiClient());

  final List<ProviderRecord> created = <ProviderRecord>[];

  @override
  Future<ProviderRecord> createProvider(ProviderRecord record) async {
    created.add(record);
    return record;
  }
}

void main() {
  late RecordingProviderService service;

  setUp(() => service = RecordingProviderService());

  Future<void> pumpForm(WidgetTester tester) async {
    // Tall surface: the merged form lazily builds offscreen sliver children
    // and Form.validate() skips unmounted fields, so every field must be
    // mounted for validation/save assertions to be meaningful.
    await tester.binding.setSurfaceSize(const Size(800, 4000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ProviderFormScreen(providerService: service)),
    ));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );

  Finder authDropdown() => find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField<String> &&
            w.decoration.labelText == 'Auth Type',
      );

  Future<void> fill(WidgetTester tester, String label, String value) async {
    final finder = field(label);
    await tester.scrollUntilVisible(
      finder,
      1000,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.enterText(finder, value);
    await tester.pump();
  }

  Future<void> selectAuth(WidgetTester tester, String label) async {
    final dropdown = authDropdown();
    await tester.ensureVisible(dropdown);
    await tester.pump();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    final btn = find.widgetWithText(FilledButton, 'Add Provider');
    await tester.scrollUntilVisible(
      btn,
      1000,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(btn);
    await tester.pumpAndSettle();
  }

  Future<void> fillRequired(WidgetTester tester) async {
    await fill(tester, 'Name *', 'Acme');
    await fill(tester, 'Base URL *', 'https://api.acme.test');
  }

  group('ProviderFormScreen auth_type variants', () {
    testWidgets("selecting None saves auth_type 'none' with no header field",
        (tester) async {
      await pumpForm(tester);
      await fillRequired(tester);
      await selectAuth(tester, 'None');

      expect(field('Auth Header Name'), findsNothing);

      await save(tester);

      expect(service.created, hasLength(1));
      expect(service.created.single.authType, 'none');
      // The merged form sends a cleared header name as '' rather than
      // omitting it, so a reset persists instead of keeping a stale name.
      expect(service.created.single.authHeaderName, isEmpty);
    });

    testWidgets('the removed Basic Auth option is no longer offered',
        (tester) async {
      // HttpProvider.chat only implements bearer/header auth; the old `basic`
      // option fell through to no Authorization header, i.e. a silently
      // broken provider. The merged form offers exactly the backend's
      // auth_type enum.
      await pumpForm(tester);
      await fillRequired(tester);

      final dropdown = authDropdown();
      await tester.ensureVisible(dropdown);
      await tester.pump();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();

      expect(find.text('Bearer Token'), findsWidgets);
      expect(find.text('Custom Header'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
      expect(find.text('Basic Auth'), findsNothing);
      expect(service.created, isEmpty);
    });

    testWidgets('the header name field is shown only for Custom Header',
        (tester) async {
      await pumpForm(tester);
      await fillRequired(tester);

      expect(field('Auth Header Name'), findsNothing);

      await selectAuth(tester, 'Custom Header');
      expect(field('Auth Header Name'), findsOneWidget);

      await selectAuth(tester, 'Bearer Token');
      expect(field('Auth Header Name'), findsNothing);

      await selectAuth(tester, 'Custom Header');
      expect(field('Auth Header Name'), findsOneWidget);

      // No write has happened yet — these are pure UI-state transitions.
      expect(service.created, isEmpty);
    });

    testWidgets('switching away from Custom Header hides its field but keeps '
        'the typed header name on the saved record', (tester) async {
      await pumpForm(tester);
      await fillRequired(tester);
      await selectAuth(tester, 'Custom Header');
      await fill(tester, 'Auth Header Name', 'x-api-key');
      await selectAuth(tester, 'None');

      // The field is gone from the UI, but _authHeaderNameCtrl still holds the
      // typed value and _buildRecord reads it regardless of _authType. This
      // locks the real (arguably surprising) behaviour — see UX-REVIEW.md.
      expect(field('Auth Header Name'), findsNothing);

      await save(tester);

      expect(service.created, hasLength(1));
      expect(service.created.single.authType, 'none');
      expect(service.created.single.authHeaderName, 'x-api-key');
    });
  });
}
