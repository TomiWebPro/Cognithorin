/// The card that lets agents answer on a subscription.
library;

import 'package:cognithor_frontend/models/plans_card.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/catalog.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/api_service/provider_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Service extends ProviderService {
  _Service() : super(ApiClient());

  Plans? plans = const Plans();
  bool opened = true;
  final List<String> did = [];

  @override
  Future<Plans> getPlans() async => plans ?? (throw ApiException(404, 'no'));

  @override
  Future<({String url, bool opened})> signInToChatGpt({
    bool otherAccount = false,
  }) async {
    did.add(otherAccount ? 'sign in to another' : 'sign in');
    plans = const Plans(chatGpt: PlanStatus(waiting: true));
    return (url: 'https://auth.openai.com/x', opened: opened);
  }

  @override
  Future<void> signOutOfChatGpt() async {
    did.add('sign out');
    plans = const Plans();
  }

  @override
  Future<ProviderRecord> connectClaudeCode() async {
    did.add('connect');
    plans = const Plans(
      claudeCode: PlanStatus(
        signedIn: true,
        onPlan: true,
        provider: 'claude-code',
      ),
    );
    return ProviderRecord(
      name: 'claude-code',
      baseUrl: 'https://x.test',
      models: const {},
    );
  }
}

void main() {
  late _Service service;
  var changed = 0;
  setUp(() {
    service = _Service();
    changed = 0;
  });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlansCard(service: service, onChanged: () => changed++),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('signing in waits for the browser, then tells about it', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Continue with ChatGPT'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Finish signing in in the browser'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(changed, 0);

    service.plans = const Plans(
      chatGpt: PlanStatus(
        signedIn: true,
        allowed: true,
        account: 'someone@example.com',
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('someone@example.com'), findsOneWidget);
    expect(changed, 1);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(service.did, ['sign in', 'sign out']);
    expect(find.text('Continue with ChatGPT'), findsOneWidget);
  });

  testWidgets('without a browser there is an address to copy', (tester) async {
    service.opened = false;
    await show(tester);
    await tester.tap(find.text('Continue with ChatGPT'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Copy'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another account is taken only when asked for', (tester) async {
    service.plans = const Plans(
      chatGpt: PlanStatus(
        signedIn: true,
        allowed: true,
        problem: 'That is another ChatGPT account. Choose …',
      ),
    );
    await show(tester);
    await tester.tap(find.text('Use this account'));
    await tester.pump();
    expect(service.did, ['sign in to another']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Claude Code connects once it is signed in there', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Not installed on this computer'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
    service.plans = const Plans(claudeCode: PlanStatus());
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('claude auth login'), findsOneWidget);
    service.plans = const Plans(
      claudeCode: PlanStatus(signedIn: true, onPlan: true),
    );
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect((find.text('Connected').evaluate().length, changed), (1, 1));
  });

  testWidgets('a server without subscriptions shows nothing', (tester) async {
    service.plans = null;
    await show(tester);
    expect(find.byType(Card), findsNothing);
  });
}
