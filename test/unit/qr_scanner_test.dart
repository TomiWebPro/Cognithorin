import 'dart:io';

import 'package:cognithor_frontend/services/qr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import '../helpers/qr_fixture.dart' as qr_fixture;


/// decodeQrFromFile is the "Load QR from File" onboarding helper. Its real
/// contract is that it never throws: every failure (missing file, corrupt or
/// non-image bytes, an image with no QR) resolves to null so the caller can
/// show a single "Could not decode QR code from file" message.
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cognithor_qr_test_');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<File> writeBytes(String name, List<int> bytes) =>
      File('${dir.path}/$name').writeAsBytes(bytes);

  test('returns null when the file does not exist', () async {
    expect(await decodeQrFromFile('${dir.path}/missing.png'), isNull);
  });

  test('returns null for an empty file', () async {
    final file = await writeBytes('empty.png', const <int>[]);
    expect(await decodeQrFromFile(file.path), isNull);
  });

  test('returns null for corrupt bytes', () async {
    final file = await writeBytes('garbage.png', const <int>[1, 2, 3, 4, 5]);
    expect(await decodeQrFromFile(file.path), isNull);
  });

  test('returns null for a valid image that contains no QR code', () async {
    final png = img.encodePng(img.Image(width: 16, height: 16));
    final file = await writeBytes('plain.png', png);

    expect(await decodeQrFromFile(file.path), isNull);
  });

  test('returns the exact payload encoded in a QR image', () async {
    const payload = 'http://192.168.1.20:4464';
    final file = await qr_fixture.writeQrPng(dir, 'url.png', payload);

    // The happy path is the mirror of the failure cases above: a scannable
    // image resolves to its text so the caller can feed it to _processQrText.
    expect(await decodeQrFromFile(file.path), payload);
  });
}
