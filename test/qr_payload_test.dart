import 'dart:convert';

import 'package:droplink/core/errors.dart';
import 'package:droplink/models/qr_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const validFingerprint =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
  final now = DateTime.utc(2026, 12, 2, 12, 0, 0);
  final validExpiry =
      now.add(const Duration(minutes: 5)).millisecondsSinceEpoch ~/ 1000;

  Map<String, dynamic> validMap() => {
        'version': 1,
        'host': '192.168.137.42',
        'port': 8443,
        'session_id': 'sess_abc123',
        'token': 'tok_xyz789',
        'fingerprint': validFingerprint,
        'device_name': 'DESKTOP-WORK',
        'expires_at': validExpiry,
      };

  group('QrPairingPayload', () {
    test('parses valid DropLink v1 QR payload', () {
      final raw = jsonEncode(validMap());
      final payload = QrPairingPayload.parse(raw, now: now);

      expect(payload.version, 1);
      expect(payload.host, '192.168.137.42');
      expect(payload.port, 8443);
      expect(payload.sessionId, 'sess_abc123');
      expect(payload.token, 'tok_xyz789');
      expect(payload.fingerprint, validFingerprint);
      expect(payload.deviceName, 'DESKTOP-WORK');
      expect(payload.expiresAt, validExpiry);
      expect(payload.ssid, isNull);
      expect(payload.passphrase, isNull);
    });

    test('parses optional hotspot ssid and passphrase from QR payload', () {
      final map = validMap()
        ..['ssid'] = 'AmrolDrop-PC'
        ..['passphrase'] = 'Secret1234';
      final payload = QrPairingPayload.parse(jsonEncode(map), now: now);

      expect(payload.ssid, 'AmrolDrop-PC');
      expect(payload.passphrase, 'Secret1234');
    });

    test('rejects expired QR payload', () {
      final map = validMap()
        ..['expires_at'] =
            now.subtract(const Duration(seconds: 1)).millisecondsSinceEpoch ~/
                1000;
      expect(
        () => QrPairingPayload.parse(jsonEncode(map), now: now),
        throwsA(
          isA<QrValidationException>()
              .having((e) => e.code, 'code', 'qr_expired'),
        ),
      );
    });

    test('rejects unsupported protocol version', () {
      final map = validMap()..['version'] = 2;
      expect(
        () => QrPairingPayload.parse(jsonEncode(map), now: now),
        throwsA(
          isA<QrValidationException>()
              .having((e) => e.code, 'code', 'unsupported_version'),
        ),
      );
    });

    test('rejects invalid host formats', () {
      for (final badHost in ['', 'https://192.168.1.1', '192.168.1.1/api', 'bad host']) {
        final map = validMap()..['host'] = badHost;
        expect(
          () => QrPairingPayload.parse(jsonEncode(map), now: now),
          throwsA(
            isA<QrValidationException>()
                .having((e) => e.code, 'code', 'invalid_host'),
          ),
        );
      }
    });

    test('rejects out-of-range port', () {
      for (final badPort in [0, -1, 65536, '8443']) {
        final map = validMap()..['port'] = badPort;
        expect(
          () => QrPairingPayload.parse(jsonEncode(map), now: now),
          throwsA(
            isA<QrValidationException>()
                .having((e) => e.code, 'code', 'invalid_port'),
          ),
        );
      }
    });

    test('rejects invalid TLS fingerprint format', () {
      for (final badFp in [
        'abcd',
        validFingerprint.toUpperCase(),
        '0123:4567',
        'z' * 64,
      ]) {
        final map = validMap()..['fingerprint'] = badFp;
        expect(
          () => QrPairingPayload.parse(jsonEncode(map), now: now),
          throwsA(
            isA<QrValidationException>()
                .having((e) => e.code, 'code', 'invalid_fingerprint'),
          ),
        );
      }
    });

    test('rejects malformed or non-object JSON', () {
      expect(
        () => QrPairingPayload.parse('not-json', now: now),
        throwsA(isA<QrValidationException>()),
      );
      expect(
        () => QrPairingPayload.parse('[1,2,3]', now: now),
        throwsA(isA<QrValidationException>()),
      );
      expect(
        () => QrPairingPayload.parse('   ', now: now),
        throwsA(isA<QrValidationException>()),
      );
    });
  });
}
