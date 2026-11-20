/// Hermetic contracts for the service layer's `Future.timeout` guards and its
/// monitoring timer. A stalled backend is the failure mode under test: every
/// network call in [BackendConnectionService] is bounded by a 3- or 5-second
/// timeout so a hung server cannot leave onboarding spinning on
/// "Connecting..." forever or wedge the background health monitor.
///
/// No test in the suite had ever returned a never-completing response, so none
/// of these timeout branches were observed. [FakeHttp] supplies the stalled
/// futures and `tester.pump` advances fake time to fire the timeout — there are
/// no real sleeps and no sockets, so the batch is fast and deterministic.
library;

import 'dart:async';

import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../helpers/fake_http.dart';

/// Credentials and token live in an in-memory map; no secure-storage or
/// shared-preferences platform channel is touched. Mirrors the helper used by
/// `backend_service_health_test.dart`.
class _TestBackendService extends BackendConnectionService {
  final Map<String, String> store = {};

  @override
  Future<void> saveCredentials(String username, String password) async {
    store['username'] = username;
    store['password'] = password;
  }

  @override
  Future<(String?, String?)> loadCredentials() async =>
      (store['username'], store['password']);

  @override
  Future<void> saveToken(String token) async {
    store['token'] = token;
  }

  @override
  Future<String?> loadToken() async => store['token'];

  @override
  Future<void> clearCredentials() async {
    store.remove('username');
    store.remove('password');
    store.remove('token');
  }
}

void main() {
  late FakeHttp fake;
  late _TestBackendService service;

  const rootBody = <String, dynamic>{
    'message': 'Cognithor backend',
    'status': 'ok',
    'version': '2.0.0',
    'timestamp': '2026-11-19T00:00:00Z',
  };
  const url = 'http://backend.test:4464';

  setUp(() {
    fake = FakeHttp();
    service = _TestBackendService();
  });

  tearDown(() => service.stopMonitoring());

  /// A response that never arrives — the stand-in for a hung backend.
  Future<http.StreamedResponse> stalled() =>
      Completer<http.StreamedResponse>().future;

  /// Reaches the connected state with a bearer token so the health check takes
  /// its authenticated `/users/me` branch.
  Future<void> connect() async {
    fake.jsonGet('', rootBody);
    await withFakeHttp(fake, () => service.tryConnect(url));
    service.setToken('tok');
  }

  group('tryConnect timeout contracts', () {
    testWidgets('a stalled root probe times out to a failed connection',
        (tester) async {
      fake.handle('GET', '', (_) => stalled());

      await withFakeHttp(fake, () async {
        final result = service.tryConnect(url);
        // The root GET is bounded at 5s; pump just past it.
        await tester.pump(const Duration(seconds: 6));
        expect(await result, isFalse);
      });

      expect(service.status, ConnectionStatus.failed);
      expect(service.error, contains('TimeoutException'));
      expect(service.backendInfo, isNull);
    });

    testWidgets('emits connecting before the probe settles', (tester) async {
      final statuses = <ConnectionStatus>[];
      void record() => statuses.add(service.status);
      service.addListener(record);
      addTearDown(() => service.removeListener(record));

      final gate = Completer<http.StreamedResponse>();
      fake.handle('GET', '', (_) => gate.future);

      await withFakeHttp(fake, () async {
        final result = service.tryConnect(url);
        await tester.pump();
        // Probe still in flight: the transient state must be published.
        expect(service.status, ConnectionStatus.connecting);
        expect(statuses, contains(ConnectionStatus.connecting));

        gate.complete(FakeHttp.json(200, rootBody));
        expect(await result, isTrue);
      });

      expect(statuses, [
        ConnectionStatus.connecting,
        ConnectionStatus.connected,
      ]);
    });

    testWidgets('a stalled authenticated identity probe times out',
        (tester) async {
      fake.jsonGet('', rootBody);
      fake.jsonPost('/token', {'access_token': 'jwt'});
      fake.handle('GET', '/users/me', (_) => stalled());

      await withFakeHttp(fake, () async {
        final result = service.tryConnect(url, username: 'u', password: 'p');
        // Root GET and /token POST are immediate; the 5s timeout belongs to
        // the /users/me GET that follows a successful login.
        await tester.pump(const Duration(seconds: 6));
        expect(await result, isFalse);
      });

      expect(service.status, ConnectionStatus.failed);
      expect(service.error, contains('TimeoutException'));
    });
  });

  group('health monitor timeout contracts', () {
    testWidgets('a stalled /health marks a connected session disconnected',
        (tester) async {
      await connect();
      fake.handle('GET', '/health', (_) => stalled());

      await withFakeHttp(fake, () async {
        service.startMonitoring();
        // Tick fires at 5s and starts a 3s /health timeout; advance past both.
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(seconds: 4));
        service.stopMonitoring();
      });

      expect(fake.wasCalled('GET', '/health'), isTrue);
      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Connection lost');
    });

    testWidgets('a stalled authenticated /users/me drops the connection',
        (tester) async {
      await connect();
      fake.jsonGet('/health', {'status': 'ok'});
      fake.handle('GET', '/users/me', (_) => stalled());

      await withFakeHttp(fake, () async {
        service.startMonitoring();
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(seconds: 4));
        service.stopMonitoring();
      });

      expect(fake.callCount('GET', '/health'), 1);
      expect(fake.wasCalled('GET', '/users/me'), isTrue);
      expect(service.status, ConnectionStatus.disconnected);
      expect(service.error, 'Connection lost');
    });

    /// `startMonitoring` cancels any existing timer before installing a new
    /// periodic one. Two calls in a row must still yield a single ticker: with
    /// two live timers, one 5s pump would produce two /health probes.
    testWidgets('starting monitoring twice leaves a single periodic timer',
        (tester) async {
      await connect();
      fake.jsonGet('/health', {'status': 'ok'});
      fake.jsonGet('/users/me', {'username': 'admin'});

      await withFakeHttp(fake, () async {
        service.startMonitoring();
        service.startMonitoring();
        await tester.pump(const Duration(seconds: 5));
        service.stopMonitoring();
      });

      expect(fake.callCount('GET', '/health'), 1);
      expect(fake.callCount('GET', '/users/me'), 1);
      expect(service.status, ConnectionStatus.connected);
    });
  });
}
