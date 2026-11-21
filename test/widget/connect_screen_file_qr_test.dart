import 'dart:convert';
import 'dart:io';

import 'package:cognithor_frontend/onboarding_screens/connect_screen.dart';
import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/qr_fixture.dart' as qr_fixture;

/// The "Load QR from File" branch of onboarding had no behaviour coverage: the
/// existing edge test only locked the *cancelled* pick, while the decode happy
/// path was tested in isolation. These tests feed a real QR PNG through the
/// picker channel and assert the resulting connect/login behaviour.
///
/// Widget tests run in a fake-async zone where real dart:io I/O never completes,
/// so [File] is redirected through [IOOverrides] to an in-memory fake: the app's
/// decoder (`img.decodeImage` + zxing) still runs for real, only the file read
/// is faked. No camera plugin, socket or platform store is touched.
class _MemoryFile implements File {
  _MemoryFile(this.path, this.bytes);

  @override
  final String path;

  final List<int> bytes;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList(bytes);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected File.${invocation.memberName}');
}

const MethodChannel _pickerChannel =
    MethodChannel('miguelruivo.flutter.plugins.filepicker');
const String _pickedPath = '/fake/picked-qr.png';

/// Runs [body] with every `File(path)` resolved from [files], so the decoder
/// sees the exact bytes the picker would have handed it.
Future<void> withQrFiles(
  Map<String, List<int>> files,
  Future<void> Function() body,
) =>
    IOOverrides.runZoned(
      body,
      createFile: (path) => _MemoryFile(path, files[path] ?? const <int>[]),
    );

/// A hand fake for the backend: every network and platform boundary is
/// recorded so tests can assert the connect/login contract without I/O.
class _FakeBackend extends BackendConnectionService {
  bool connectResult = true;
  String? tokenToReturn = 'qr-token';
  String? loginTokenToReturn = 'login-jwt';

  final List<(String, String?, String?)> tries = [];
  final List<String> savedUrls = [];
  final List<(String, String)> savedCredentials = [];
  final List<String?> setTokens = [];

  String? _token;

  @override
  Future<String?> autoDetect() async => null; // hermetic: no port probes

  // The merged init path awaits loadCredentials (secure storage) before its
  // first probe; stub it so pumps are not gated on a platform channel.
  @override
  Future<(String?, String?)> loadCredentials() async => (null, null);

  @override
  Future<bool> tryConnect(String url, {String? username, String? password}) async {
    tries.add((url, username, password));
    if (connectResult) _token = tokenToReturn;
    return connectResult;
  }

  @override
  Future<String?> login(String username, String password) async =>
      loginTokenToReturn;

  @override
  BackendInfo? get backendInfo => BackendInfo(
        message: 'Cognithor',
        status: 'ok',
        version: '1.0',
        timestamp: 'now',
      );

  @override
  String? get token => _token;

  @override
  String? get error => connectResult ? null : 'connect failed';

  @override
  void setToken(String? value) {
    setTokens.add(value);
    _token = value;
  }

  @override
  Future<void> saveUrl(String url) async => savedUrls.add(url);

  @override
  Future<void> saveCredentials(String username, String password) async =>
      savedCredentials.add((username, password));
}

void main() {
  late _FakeBackend backend;
  late ApiClient apiClient;
  late int connectedCalls;
  late Map<String, List<int>> files;

  setUp(() {
    backend = _FakeBackend();
    apiClient = ApiClient();
    connectedCalls = 0;
    files = <String, List<int>>{};
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pickerChannel, null);
  });

  Future<void> pumpConnect(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConnectContent(
            backendService: backend,
            apiClient: apiClient,
            onConnected: () => connectedCalls++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Wires the picker to return [_pickedPath], taps "Load QR from File" and
  /// lets the decode plus the resulting connect/login settle.
  Future<void> pickPickedQr(WidgetTester tester, List<int> bytes) async {
    files[_pickedPath] = bytes;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pickerChannel, (call) async {
      return <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'qr.png',
          'path': _pickedPath,
          'size': bytes.length,
        },
      ];
    });

    final finder = find.widgetWithText(TextButton, 'Load QR from File');
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  String passkey({
    required String host,
    required int port,
    required String username,
    required String password,
  }) =>
      base64.encode(utf8.encode(jsonEncode({
            'host': host,
            'port': port,
            'username': username,
            'password': password,
          })));

  testWidgets('a picked URL QR detects the backend, then login completes it',
      (tester) async {
    await withQrFiles(files, () async {
      await pumpConnect(tester);
      await pickPickedQr(
        tester,
        qr_fixture.makeQrPngBytes('http://192.168.5.7:9001'),
      );

      // A URL QR carries only an address: it connects (no credentials) and
      // stops at the "Backend Found" card until the user logs in.
      const url = 'http://192.168.5.7:9001';
      expect(backend.tries, [(url, null, null)]);
      expect(find.text('Backend Found'), findsOneWidget);
      expect(backend.savedUrls, isEmpty);
      expect(backend.savedCredentials, isEmpty);
      expect(connectedCalls, 0);

      // Login re-probes with the entered credentials via tryConnect.
      final username = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Username',
      );
      final password = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Password',
      );
      await tester.enterText(username, 'admin');
      await tester.enterText(password, 'pw');
      await tester.tap(find.widgetWithText(FilledButton, 'Login'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(backend.savedUrls, [url]);
      expect(backend.savedCredentials, [('admin', 'pw')]);
      expect(backend.setTokens, isEmpty);
      expect(apiClient.token, 'qr-token');
      // baseUrl is the parent's job (MyApp._onConnected); ConnectContent only
      // sets it directly on the credential-carrying (passkey) path.
      expect(connectedCalls, 1);
    });
  });

  testWidgets('a picked passkey QR loads its credentials and connects',
      (tester) async {
    await withQrFiles(files, () async {
      await pumpConnect(tester);
      await pickPickedQr(
        tester,
        qr_fixture.makeQrPngBytes(
          passkey(
            host: '10.0.0.2',
            port: 4464,
            username: 'scanner',
            password: 'pw',
          ),
        ),
      );

      expect(backend.tries, [
        ('http://10.0.0.2:4464', 'scanner', 'pw'),
      ]);
      expect(backend.savedUrls, ['http://10.0.0.2:4464']);
      expect(backend.savedCredentials, [('scanner', 'pw')]);
      expect(apiClient.token, 'qr-token');
      expect(connectedCalls, 1);
      expect(find.text('Passkey loaded'), findsOneWidget);
    });
  });

  testWidgets('a picked non-decodable file shows an error and never connects',
      (tester) async {
    // decodeQrFromFile resolves to null for corrupt bytes, the same outcome as
    // a real image with no QR code in it (see qr_scanner_test).
    await withQrFiles(files, () async {
      await pumpConnect(tester);
      await pickPickedQr(tester, const <int>[1, 2, 3]);

      expect(
        find.text('Could not decode QR code from file'),
        findsOneWidget,
      );
      expect(backend.tries, isEmpty);
      expect(backend.savedUrls, isEmpty);
      expect(connectedCalls, 0);
      expect(find.text('Manual Entry'), findsOneWidget);
    });
  });

  testWidgets('a picked QR with non-URL text shows the invalid-scan error and '
      'never connects', (tester) async {
    // A *decodable* QR whose payload is neither a URL nor a passkey reaches
    // _processQrText's fallback. The camera path locks that error, but the
    // file path — a distinct entry point into the same method — had no test
    // for it, so its error wiring could silently diverge.
    await withQrFiles(files, () async {
      await pumpConnect(tester);
      await pickPickedQr(tester, qr_fixture.makeQrPngBytes('hello world'));

      expect(
        find.text('Scanned QR does not contain a valid URL or passkey'),
        findsOneWidget,
      );
      expect(backend.tries, isEmpty);
      expect(backend.savedUrls, isEmpty);
      expect(connectedCalls, 0);
      expect(find.text('Manual Entry'), findsOneWidget);
    });
  });
}
