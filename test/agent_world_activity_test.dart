import 'package:cognithor_frontend/dashboard/agent_world_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/models.dart';
import 'package:cognithor_frontend/services/cancel_token.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _agent = {'agent_id': 'a1', 'name': 'Atlas', 'status': 'active'};

class _ActivityClient extends ApiClient {
  @override
  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? queryParams,
    CancelToken? cancelToken,
    bool notifyUnauthorized = true,
  }) async => switch (path) {
    '/agents/a1/runs' => {
      'run': {
        'run_id': 'r1',
        'agent_id': 'a1',
        'goal': 'Review the open tabs',
        'status': 'running',
      },
    },
    '/agents/a1/runtime' => {'agent': _agent},
    _ => {'context': ''},
  };

  @override
  Stream<Map<String, dynamic>> eventStream(
    String path, {
    required int afterSeq,
    required http.Client client,
  }) async* {
    for (var seq = 1; seq <= 8; seq++) {
      yield {
        'v': 1,
        'seq': seq,
        'run_id': 'r1',
        'agent_id': 'a1',
        'type': seq == 8 ? 'inference_finished' : 'turn_started',
        'data': seq == 8 ? {'output_tokens': 42} : {'turn': seq},
      };
    }
  }
}

void main() {
  testWidgets('Run controls and readable activity fit desktop and phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.physicalSize = const Size(360, 800);

    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.3)),
          child: child!,
        ),
        home: AgentWorldScreen(
          apiClient: _ActivityClient(),
          initialRuntime: AgentRuntime.fromJson({'agent': _agent}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Run activity'), findsOneWidget);
    expect(find.text('Review the open tabs'), findsOneWidget);
    expect(find.text('Cancel run').hitTestable(), findsOneWidget);
    expect(find.textContaining('42 output tokens'), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(1440, 1000);
    await tester.pumpAndSettle();
    final older = find.text('Show older events (2)');
    await tester.ensureVisible(older);
    await tester.tap(older);
    await tester.pumpAndSettle();
    expect(find.text('Turn 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
