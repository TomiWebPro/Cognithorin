import 'dart:async';

import 'package:cognithor_frontend/services/cancel_token.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<CancelToken> tokens;

  CancelToken newToken() {
    final token = CancelToken();
    tokens.add(token);
    return token;
  }

  setUp(() => tokens = <CancelToken>[]);

  tearDown(() {
    // Each CancellableRequest arms a 1s no-op timer; cancelling the token
    // clears it so no timer outlives its test.
    for (final token in tokens) {
      token.cancel();
    }
  });

  /// `fetch` is `async` and suspends on `await _request()` before it adopts
  /// `completer.future`, so a cancel that completes the inner completer with an
  /// error can briefly surface that error to the zone's uncaught-error hook
  /// before any caller can attach a handler. Contain that transient
  /// notification in a child zone and assert it is only ever the expected
  /// [CancelledException], keeping the real `fetch()` assertions intact.
  Future<void> inCancellationZone(Future<void> Function() body) async {
    final errors = <Object>[];
    await runZonedGuarded<Future<void>>(
      body,
      (error, _) => errors.add(error),
    );
    await Future<void>.delayed(Duration.zero);
    expect(errors, everyElement(isA<CancelledException>()));
  }

  group('CancelToken', () {
    test('starts not cancelled', () {
      expect(newToken().isCancelled, isFalse);
    });

    test('cancel flips isCancelled and fires every callback exactly once', () {
      final token = newToken();
      var count = 0;
      token.addCancelCallback(() => count++);
      token.addCancelCallback(() => count += 10);

      token.cancel();

      expect(token.isCancelled, isTrue);
      expect(count, 11);
    });

    test('cancel is idempotent', () {
      final token = newToken();
      var count = 0;
      token.addCancelCallback(() => count++);

      token.cancel();
      token.cancel();

      expect(count, 1);
    });

    test('a callback registered after cancellation fires immediately', () {
      final token = newToken();
      token.cancel();

      var fired = 0;
      token.addCancelCallback(() => fired++);

      expect(fired, 1);
    });
  });

  group('CancellableRequest', () {
    test('completes with the request result when not cancelled', () async {
      final request = CancellableRequest<int>(() async => 42, newToken());

      await expectLater(request.fetch(), completion(42));
    });

    test('propagates an error thrown by the request', () async {
      final request = CancellableRequest<int>(
        () async => throw StateError('boom'),
        newToken(),
      );

      await expectLater(request.fetch(), throwsA(isA<StateError>()));
    });

    test('a pre-cancelled token yields CancelledException and discards the '
        'result', () async {
      final token = newToken();
      token.cancel();
      var calls = 0;
      final request = CancellableRequest<int>(() async {
        calls++;
        return 7;
      }, token);

      await inCancellationZone(() async {
        await expectLater(
          request.fetch(),
          throwsA(isA<CancelledException>()),
        );
      });
      // The request is still invoked; only its result is thrown away.
      expect(calls, 1);
    });

    test('cancelling mid-flight completes with CancelledException', () async {
      final token = newToken();
      final gate = Completer<int>();
      final request = CancellableRequest<int>(() => gate.future, token);

      await inCancellationZone(() async {
        final future = request.fetch();
        token.cancel();
        gate.complete(99);

        await expectLater(future, throwsA(isA<CancelledException>()));
        await Future<void>.delayed(Duration.zero);
      });
    });

    test('CancelledException has a readable message', () {
      expect(CancelledException().toString(), 'Request cancelled');
    });
  });
}
