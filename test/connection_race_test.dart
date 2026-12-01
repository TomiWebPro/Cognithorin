import 'dart:async';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'helpers/fake_http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('disconnect invalidates an in-flight connection attempt', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final response = Completer<http.StreamedResponse>();
    final fake = FakeHttp()..handle('GET', '', (_) => response.future);
    final service = BackendConnectionService();
    final pending = withFakeHttp(
      fake,
      () => service.tryConnect('http://localhost:4464'),
    );
    service.disconnect();
    response.complete(
      http.StreamedResponse(Stream.value('{"name":"test"}'.codeUnits), 200),
    );
    expect(await pending, isFalse);
    expect(service.status, ConnectionStatus.disconnected);
    expect(service.currentUrl, isNull);
    await service.clearCredentials();
  });
}
