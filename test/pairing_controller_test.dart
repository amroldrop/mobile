import 'dart:convert';
import 'dart:io';

import 'package:droplink/core/errors.dart';
import 'package:droplink/core/lifecycle_state.dart';
import 'package:droplink/pairing/pairing_controller.dart';
import 'package:droplink/storage/secure_credential_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_certs.dart';

class _InMemorySecureStore implements SecureKeyValueAdapter {
  final Map<String, String> values = {};

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  group('PairingController lifecycle & SecureCredentialStore', () {
    late HttpServer server;
    late _InMemorySecureStore kv;
    late SecureCredentialStore credStore;
    bool rejectReconnect = false;

    setUp(() async {
      rejectReconnect = false;
      kv = _InMemorySecureStore();
      credStore = SecureCredentialStore(adapter: kv);

      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        createTestServerSecurityContext(),
      );

      server.listen((request) async {
        if (WebSocketTransformer.isUpgradeRequest(request)) {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.add(jsonEncode({
            'event': 'device_connected',
            'timestamp': 1700000000,
            'data': {
              'device_id': 'dev_1',
              'device_name': 'Pixel',
              'platform': 'android',
              'is_connected': true,
            },
          }));
          return;
        }

        final body = await utf8.decoder.bind(request).join();
        if (request.uri.path == '/api/v1/pair' && request.method == 'POST') {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'device_id': decoded['device_id'],
              'session_id': decoded['session_id'],
              'auth_token': 'auth_tok_1',
              'reconnect_secret': 'rec_sec_1',
              'laptop_name': 'WORK-LAPTOP',
              'expires_at': 1893456000,
            }));
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/reconnect' &&
            request.method == 'POST') {
          if (rejectReconnect) {
            request.response
              ..statusCode = HttpStatus.unauthorized
              ..headers.contentType = ContentType.json
              ..write(jsonEncode({
                'error': {
                  'code': 'device_revoked',
                  'message': 'Device was revoked on host',
                  'details': null,
                }
              }));
            await request.response.close();
            return;
          }
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'device_id': 'dev_1',
              'session_id': 'sess_new',
              'auth_token': 'auth_tok_2',
              'reconnect_secret': 'rec_sec_2',
              'laptop_name': 'WORK-LAPTOP',
              'expires_at': 1893456000,
            }));
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('pairs via QR, persists credentials, reconnects without QR, and handles revocation',
        () async {
      final controller = PairingController(credentialStore: credStore);
      await controller.initialize(deviceName: 'Pixel 9', autoReconnect: false);
      expect(controller.state, ConnectionLifecycleState.disconnected);

      final qrJson = jsonEncode({
        'version': 1,
        'host': '127.0.0.1',
        'port': server.port,
        'session_id': 'sess_init',
        'token': 'pair_tok',
        'fingerprint': testCert1Fingerprint,
        'device_name': 'WORK-LAPTOP',
        'expires_at':
            DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 300,
      });

      await controller.pairFromQrJson(qrJson, deviceName: 'Pixel 9');
      expect(controller.state, ConnectionLifecycleState.connected);
      expect(controller.activeCredentials?.laptopName, 'WORK-LAPTOP');
      expect(controller.activeCredentials?.authToken, 'auth_tok_1');
      expect(controller.trustedLaptops, hasLength(1));

      await controller.disconnect();
      expect(controller.state, ConnectionLifecycleState.disconnected);

      // Reconnect using stored credentials without scanning QR again
      final reconnected = await controller.reconnectStored(
        deviceName: 'Pixel 9',
      );
      expect(reconnected, isTrue);
      expect(controller.state, ConnectionLifecycleState.connected);
      expect(controller.activeCredentials?.authToken, 'auth_tok_2');
      expect(controller.activeCredentials?.reconnectSecret, 'rec_sec_2');

      // Revoked device transitions cleanly to sessionExpired
      rejectReconnect = true;
      final rejected = await controller.reconnectStored(deviceName: 'Pixel 9');
      expect(rejected, isFalse);
      expect(controller.state, ConnectionLifecycleState.sessionExpired);
      expect(controller.errorMessage, contains('revoked'));

      // Expired QR throws without modifying state
      final expiredQr = jsonEncode({
        'version': 1,
        'host': '127.0.0.1',
        'port': server.port,
        'session_id': 'sess_init',
        'token': 'pair_tok',
        'fingerprint': testCert1Fingerprint,
        'device_name': 'WORK-LAPTOP',
        'expires_at': 1000,
      });
      await expectLater(
        controller.pairFromQrJson(expiredQr, deviceName: 'Pixel 9'),
        throwsA(isA<QrValidationException>()),
      );

      controller.dispose();
    });
  });
}
