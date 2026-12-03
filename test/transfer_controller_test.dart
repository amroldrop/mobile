import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:droplink/models/transfer_item.dart';
import 'package:droplink/pairing/pairing_controller.dart';
import 'package:droplink/storage/saf_storage_service.dart';
import 'package:droplink/storage/secure_credential_store.dart';
import 'package:droplink/transfer/transfer_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_certs.dart';

class _InMemoryKv implements SecureKeyValueAdapter {
  final Map<String, String> _map = {};

  @override
  Future<void> delete(String key) async => _map.remove(key);

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

class _FakeSafStorageService extends SafStorageService {
  final List<int> writtenBytes = [];
  bool aborted = false;
  bool closed = false;
  int availableBytes = 1024 * 1024 * 1024;
  bool hasPermission = true;

  @override
  Future<bool> hasFolderPermission(String treeUri) async => hasPermission;

  @override
  Future<int?> getAvailableSpaceBytes(String? treeUri) async => availableBytes;

  @override
  Future<SafWriteHandle> openOutputFile({
    required String treeUri,
    required String fileName,
    String mimeType = 'application/octet-stream',
  }) async {
    writtenBytes.clear();
    aborted = false;
    closed = false;
    return SafWriteHandle(
      handleId: 'h_out_1',
      documentUri: 'content://saf/doc/1',
      fileName: fileName,
    );
  }

  @override
  Future<void> writeChunk(String handleId, Uint8List bytes) async {
    writtenBytes.addAll(bytes);
  }

  @override
  Future<String?> closeOutputFile(String handleId) async {
    closed = true;
    return 'content://saf/doc/1';
  }

  @override
  Future<void> abortOutputFile(String handleId) async {
    aborted = true;
    writtenBytes.clear();
  }
}

void main() {
  group('TransferController bidirectional streaming & SAF integration', () {
    late HttpServer server;
    late List<WebSocket> sockets;
    late List<int> serverReceivedUpload;
    late Uint8List downloadPayload;
    late String downloadSha;
    late _FakeSafStorageService fakeSaf;

    setUp(() async {
      sockets = [];
      serverReceivedUpload = [];
      fakeSaf = _FakeSafStorageService();

      downloadPayload = Uint8List.fromList(
        List<int>.generate(128 * 1024, (i) => (i * 7) % 256),
      );
      downloadSha = sha256.convert(downloadPayload).toString();

      server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        createTestServerSecurityContext(),
      );

      server.listen((request) async {
        if (WebSocketTransformer.isUpgradeRequest(request)) {
          final ws = await WebSocketTransformer.upgrade(request);
          sockets.add(ws);
          return;
        }

        if (request.uri.path == '/api/v1/pair' && request.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'device_id': body['device_id'],
              'session_id': body['session_id'],
              'auth_token': 'tok_1',
              'reconnect_secret': 'rec_1',
              'laptop_name': 'TEST-PC',
              'expires_at': 1893456000,
            }));
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/transfers' &&
            request.method == 'GET') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'transfers': []}));
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/transfers' &&
            request.method == 'POST') {
          final body = jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
          request.response
            ..statusCode = HttpStatus.created
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'transfer': {
                'transfer_id': 'tr_up_1',
                'file_name': body['file_name'],
                'file_size': body['file_size'],
                'bytes_transferred': 0,
                'mime_type': body['mime_type'],
                'direction': 'upload',
                'status': 'pending',
                'sha256': null,
                'sha256_verified': false,
                'speed_bytes_per_sec': 0.0,
                'supports_range': true,
                'created_at': 1,
                'updated_at': 1,
              }
            }));
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/transfers/tr_up_1/upload' &&
            request.method == 'POST') {
          await for (final chunk in request) {
            serverReceivedUpload.addAll(chunk);
          }
          final digest = sha256.convert(serverReceivedUpload).toString();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({
              'transfer': {
                'transfer_id': 'tr_up_1',
                'file_name': 'upload.bin',
                'file_size': serverReceivedUpload.length,
                'bytes_transferred': serverReceivedUpload.length,
                'direction': 'upload',
                'status': 'completed',
                'sha256': digest,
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

        if (request.uri.path == '/api/v1/transfers/tr_dl_1/download' &&
            request.method == 'GET') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..headers.set('X-File-Sha256', downloadSha)
            ..contentLength = downloadPayload.length
            ..add(downloadPayload);
          await request.response.close();
          return;
        }

        if (request.uri.path == '/api/v1/transfers/tr_dl_bad_sha/download' &&
            request.method == 'GET') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..headers.set('X-File-Sha256', '0' * 64)
            ..contentLength = downloadPayload.length
            ..add(downloadPayload);
          await request.response.close();
          return;
        }

        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
    });

    tearDown(() async {
      for (final ws in sockets) {
        await ws.close();
      }
      await server.close(force: true);
    });

    test('uploads local file stream, downloads incoming WS transfer to SAF, and checks space',
        () async {
      final credStore = SecureCredentialStore(adapter: _InMemoryKv());
      final pairing = PairingController(credentialStore: credStore);
      await pairing.initialize(deviceName: 'Pixel', autoReconnect: false);

      final qrJson = jsonEncode({
        'version': 1,
        'host': '127.0.0.1',
        'port': server.port,
        'session_id': 's1',
        'token': 't1',
        'fingerprint': testCert1Fingerprint,
        'device_name': 'TEST-PC',
        'expires_at':
            DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000 + 300,
      });
      await pairing.pairFromQrJson(qrJson, deviceName: 'Pixel');

      final transfers = TransferController(
        pairingController: pairing,
        safStorage: fakeSaf,
        getSafTreeUri: () => 'content://saf/tree/downloads',
      );

      final tempDir = await Directory.systemTemp.createTemp('droplink_up_');
      addTearDown(() => tempDir.delete(recursive: true));
      final uploadFile = File('${tempDir.path}/upload.bin');
      final uploadBytes = Uint8List.fromList(
        List<int>.generate(96 * 1024, (i) => i % 256),
      );
      await uploadFile.writeAsBytes(uploadBytes);

      await transfers.enqueueUploads([
        UploadSourceFile(
          fileName: 'upload.bin',
          fileSize: uploadBytes.length,
          uriString: uploadFile.uri.toString(),
          localFilePath: uploadFile.path,
        ),
      ]);

      for (var i = 0; i < 40; i++) {
        if (transfers.transfers.isNotEmpty &&
            transfers.transfers.first.status == TransferStatus.completed) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(transfers.transfers.first.status, TransferStatus.completed);
      expect(transfers.transfers.first.sha256Verified, isTrue);
      expect(serverReceivedUpload, equals(uploadBytes));

      // Push an incoming download event over WebSocket
      sockets.first.add(jsonEncode({
        'event': 'transfer_started',
        'timestamp': 10,
        'data': {
          'transfer_id': 'tr_dl_1',
          'file_name': 'incoming.bin',
          'file_size': downloadPayload.length,
          'bytes_transferred': 0,
          'direction': 'download',
          'status': 'pending',
          'sha256': downloadSha,
          'sha256_verified': false,
          'speed_bytes_per_sec': 0.0,
          'supports_range': true,
          'created_at': 10,
          'updated_at': 10,
        },
      }));

      for (var i = 0; i < 40; i++) {
        final match = transfers.transfers
            .where((t) => t.transferId == 'tr_dl_1')
            .toList();
        if (match.isNotEmpty && match.first.status == TransferStatus.completed) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final dlItem =
          transfers.transfers.firstWhere((t) => t.transferId == 'tr_dl_1');
      expect(dlItem.status, TransferStatus.completed);
      expect(dlItem.sha256Verified, isTrue);
      expect(dlItem.localDestinationUri, 'content://saf/doc/1');
      expect(fakeSaf.closed, isTrue);
      expect(fakeSaf.aborted, isFalse);
      expect(fakeSaf.writtenBytes, equals(downloadPayload));

      // Insufficient storage fails cleanly without writing
      fakeSaf.availableBytes = 1024;
      sockets.first.add(jsonEncode({
        'event': 'transfer_started',
        'timestamp': 11,
        'data': {
          'transfer_id': 'tr_dl_too_big',
          'file_name': 'huge.bin',
          'file_size': 5000000,
          'bytes_transferred': 0,
          'direction': 'download',
          'status': 'pending',
          'sha256': null,
          'sha256_verified': false,
          'speed_bytes_per_sec': 0.0,
          'supports_range': true,
          'created_at': 11,
          'updated_at': 11,
        },
      }));

      for (var i = 0; i < 20; i++) {
        final match = transfers.transfers
            .where((t) => t.transferId == 'tr_dl_too_big')
            .toList();
        if (match.isNotEmpty && match.first.status == TransferStatus.failed) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final bigItem =
          transfers.transfers.firstWhere((t) => t.transferId == 'tr_dl_too_big');
      expect(bigItem.status, TransferStatus.failed);
      expect(bigItem.errorMessage, contains('free space'));

      // Checksum mismatch aborts SAF write and deletes incomplete file
      fakeSaf.availableBytes = 1024 * 1024 * 1024;
      sockets.first.add(jsonEncode({
        'event': 'transfer_started',
        'timestamp': 12,
        'data': {
          'transfer_id': 'tr_dl_bad_sha',
          'file_name': 'corrupt.bin',
          'file_size': downloadPayload.length,
          'bytes_transferred': 0,
          'direction': 'download',
          'status': 'pending',
          'sha256': '0' * 64,
          'sha256_verified': false,
          'speed_bytes_per_sec': 0.0,
          'supports_range': true,
          'created_at': 12,
          'updated_at': 12,
        },
      }));

      for (var i = 0; i < 40; i++) {
        final match = transfers.transfers
            .where((t) => t.transferId == 'tr_dl_bad_sha')
            .toList();
        if (match.isNotEmpty && match.first.status == TransferStatus.failed) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final badItem =
          transfers.transfers.firstWhere((t) => t.transferId == 'tr_dl_bad_sha');
      expect(badItem.status, TransferStatus.failed);
      expect(badItem.errorMessage, contains('SHA-256'));
      expect(fakeSaf.aborted, isTrue);
      expect(fakeSaf.writtenBytes, isEmpty);

      transfers.dispose();
      pairing.dispose();
    });
  });
}
