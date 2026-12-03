import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:droplink/core/errors.dart';
import 'package:droplink/models/transfer_item.dart';
import 'package:droplink/networking/droplink_api_client.dart';
import 'package:droplink/networking/tls_pinning.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_certs.dart';

void main() {
  group('TLS certificate fingerprint pinning against real HttpServer', () {
    late HttpServer server;

    setUp(() async {
      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        createTestServerSecurityContext(),
      );
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('accepts server when DER SHA-256 fingerprint matches strictly', () async {
      server.listen((request) async {
        if (request.uri.path == '/api/v1/health') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'status': 'ok'}));
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });

      final client = DropLinkApiClient(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        fingerprint: testCert1Fingerprint,
      );
      addTearDown(client.close);

      final res = await client.healthCheck();
      expect(res['status'], 'ok');
    });

    test('rejects server when DER SHA-256 fingerprint does not match', () async {
      server.listen((request) async {
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
      });

      final client = DropLinkApiClient(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        fingerprint: testCert2Fingerprint,
      );
      addTearDown(client.close);

      await expectLater(
        client.healthCheck(),
        throwsA(isA<CertificatePinningException>()),
      );
    });

    test('rejects malformed or arbitrary fingerprints', () async {
      server.listen((request) async {
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
      });

      final pinned = createPinnedHttpClient(expectedFingerprintHex: 'not-a-pin');
      addTearDown(() => pinned.close(force: true));

      await expectLater(
        pinned.getUrl(
          Uri.parse('https://127.0.0.1:${server.port}/api/v1/health'),
        ),
        throwsA(isA<HandshakeException>()),
      );
    });

    test('streams upload and Range download with SHA-256 verification and structured errors',
        () async {
      final payloadBytes = Uint8List.fromList(
        List<int>.generate(256 * 1024, (i) => i % 251),
      );
      final payloadSha = sha256.convert(payloadBytes).toString();
      final uploadedBytes = BytesBuilder(copy: false);

      server.listen((request) async {
        if (request.uri.path == '/api/v1/transfers/tr_up/upload' &&
            request.method == 'POST') {
          await for (final chunk in request) {
            uploadedBytes.add(chunk);
          }
          final gotSha = sha256.convert(uploadedBytes.toBytes()).toString();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'transfer': {
                'transfer_id': 'tr_up',
                'file_name': 'sample.bin',
                'file_size': payloadBytes.length,
                'bytes_transferred': uploadedBytes.length,
                'direction': 'upload',
                'status': 'completed',
                'sha256': gotSha,
                'sha256_verified': true,
                'speed_bytes_per_sec': 1024.0,
                'supports_range': true,
                'created_at': 1,
                'updated_at': 2,
              }
            }));
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/transfers/tr_dl/download' &&
            request.method == 'GET') {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          if (range != null && range.startsWith('bytes=')) {
            final start = int.parse(range.substring(6).split('-').first);
            final slice = payloadBytes.sublist(start);
            request.response
              ..statusCode = HttpStatus.partialContent
              ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
              ..headers.set(
                HttpHeaders.contentRangeHeader,
                'bytes $start-${payloadBytes.length - 1}/${payloadBytes.length}',
              )
              ..headers.set('X-File-Sha256', payloadSha)
              ..contentLength = slice.length
              ..add(slice);
          } else {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
              ..headers.set('X-File-Sha256', payloadSha)
              ..contentLength = payloadBytes.length
              ..add(payloadBytes);
          }
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/session') {
          request.response
            ..statusCode = HttpStatus.unauthorized
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'error': {
                'code': 'session_expired',
                'message': 'Session expired',
                'details': null,
              }
            }));
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      final client = DropLinkApiClient(
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        fingerprint: testCert1Fingerprint,
        authToken: 'test-token',
      );
      addTearDown(client.close);

      // 1. Streaming chunked upload + SHA-256 verification
      Stream<Uint8List> chunkStream() async* {
        const chunkSize = 32 * 1024;
        for (var i = 0; i < payloadBytes.length; i += chunkSize) {
          final end = (i + chunkSize < payloadBytes.length)
              ? i + chunkSize
              : payloadBytes.length;
          yield Uint8List.sublistView(payloadBytes, i, end);
        }
      }

      final uploadItem = await client.uploadTransferStream(
        transferId: 'tr_up',
        byteStream: chunkStream(),
        totalBytes: payloadBytes.length,
      );
      expect(uploadItem.status, TransferStatus.completed);
      expect(uploadItem.sha256, payloadSha);
      expect(uploadedBytes.toBytes(), equals(payloadBytes));

      // 2. Full download + SHA-256 verification
      final fullDownload = BytesBuilder();
      final dlSha = await client.downloadTransferStream(
        transferId: 'tr_dl',
        onChunk: (chunk) async => fullDownload.add(chunk),
      );
      expect(dlSha, payloadSha);
      expect(fullDownload.toBytes(), equals(payloadBytes));

      // 3. HTTP Range resumed download
      final resumed = BytesBuilder();
      await client.downloadTransferStream(
        transferId: 'tr_dl',
        startOffset: 100000,
        onChunk: (chunk) async => resumed.add(chunk),
      );
      expect(resumed.toBytes(), equals(payloadBytes.sublist(100000)));

      // 4. Structured backend JSON error parsing
      await expectLater(
        client.getSession(),
        throwsA(
          isA<DropLinkException>()
              .having((e) => e.code, 'code', 'session_expired')
              .having((e) => e.isAuthFailure, 'isAuthFailure', isTrue),
        ),
      );
    });
  });
}
