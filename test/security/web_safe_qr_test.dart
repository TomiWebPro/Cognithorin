/// Locks the web half of #358: QR onboarding must work where `dart:io` does not
/// exist. The decoder is bytes-in/bytes-out so Flutter web can hand it the file
/// picker's bytes directly; path-based file reading is isolated behind a
/// native-only conditional import and must not leak into the shared library.
///
/// The decode cases are hermetic — a real QR PNG is generated in memory by the
/// existing fixture helper, no socket or platform channel is used.
library;

import 'dart:io';

import 'package:cognithor_frontend/services/qr_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../helpers/qr_fixture.dart' as qr_fixture;

const _scannerSource = 'lib/services/qr_scanner.dart';
const _connectSource = 'lib/onboarding_screens/connect_screen.dart';

void main() {
  group('web-safe QR decoding', () {
    test('the shared decoder library never imports dart:io', () {
      final source = File(_scannerSource).readAsStringSync();
      expect(
        source,
        isNot(contains("import 'dart:io'")),
        reason: 'dart:io is unavailable on Flutter web; a direct import here '
            'breaks the whole web build even though decoding is pure Dart.',
      );
      expect(source, isNot(contains('import "dart:io"')));
      expect(
        source,
        contains('if (dart.library.io)'),
        reason: 'Path reading must be a native-only conditional import.',
      );
    });

    test('decodeQrFromBytes resolves the exact payload of a real QR PNG', () {
      const payload = 'http://192.168.1.20:4464';
      final png = qr_fixture.makeQrPngBytes(payload);

      expect(decodeQrFromBytes(png), payload);
    });

    test('decodeQrFromBytes fails closed on empty and corrupt bytes', () {
      expect(decodeQrFromBytes(const <int>[]), isNull);
      expect(decodeQrFromBytes(const <int>[1, 2, 3, 4, 5]), isNull);
    });

    test('decodeQrFromBytes returns null for an image with no QR code', () {
      final plain = img.encodePng(img.Image(width: 16, height: 16));
      expect(decodeQrFromBytes(plain), isNull);
    });

    test('the connect screen feeds picker bytes to the web-safe decoder', () {
      final source = File(_connectSource).readAsStringSync();
      expect(
        source,
        contains('withData: true'),
        reason: 'Without withData the web file picker supplies no bytes.',
      );
      expect(
        source,
        contains('decodeQrFromBytes(bytes)'),
        reason: 'The picker bytes must go straight to the bytes-based decoder '
            'so file QR works on web, where no file path exists.',
      );
    });
  });
}
