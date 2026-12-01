import 'dart:async';
import 'package:cognithor_frontend/services/backend_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('disconnect invalidates an in-flight connection attempt', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final response = Completer<http.Response>();
    final service = BackendConnectionService(probe: (_) => response.future);
    final pending = service.tryConnect('http://localhost:4464');
    service.disconnect();
    response.complete(http.Response('{"name":"test"}', 200));
    expect(await pending, isFalse);
    expect(service.status, ConnectionStatus.disconnected);
    expect(service.currentUrl, isNull);
    await service.clearCredentials();
  });
}
