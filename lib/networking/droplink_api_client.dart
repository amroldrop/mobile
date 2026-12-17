import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../core/constants.dart';
import '../core/errors.dart';
import '../models/transfer_item.dart';
import 'tls_pinning.dart';

class PairApiResponse {
  const PairApiResponse({
    required this.deviceId,
    required this.sessionId,
    required this.authToken,
    required this.reconnectSecret,
    required this.laptopName,
    required this.expiresAt,
  });

  final String deviceId;
  final String sessionId;
  final String authToken;
  final String reconnectSecret;
  final String laptopName;
  final int expiresAt;

  factory PairApiResponse.fromJson(Map<String, dynamic> json) {
    return PairApiResponse(
      deviceId: json['device_id'] as String? ?? '',
      sessionId: json['session_id'] as String? ?? '',
      authToken: json['auth_token'] as String? ?? '',
      reconnectSecret: json['reconnect_secret'] as String? ?? '',
      laptopName: json['laptop_name'] as String? ?? 'Windows PC',
      expiresAt: (json['expires_at'] as num?)?.toInt() ?? 0,
    );
  }
}

class DownloadHeaders {
  const DownloadHeaders({
    required this.statusCode,
    required this.supportsRange,
    this.contentLength,
    this.fileSha256,
  });

  final int statusCode;
  final bool supportsRange;
  final int? contentLength;
  final String? fileSha256;
}

class _DigestCaptureSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) {
    digest = data;
  }

  @override
  void close() {}
}

typedef HttpClientFactory = HttpClient Function({
  required String expectedFingerprintHex,
  Duration connectionTimeout,
});

/// Pin-enforced HTTPS client for the DropLink v1 REST & streaming transfer API.
class DropLinkApiClient {
  DropLinkApiClient({
    required this.host,
    required this.port,
    required this.fingerprint,
    this.authToken,
    HttpClientFactory? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? createPinnedHttpClient;

  final String host;
  final int port;
  final String fingerprint;
  String? authToken;

  final HttpClientFactory _httpClientFactory;
  HttpClient? _client;

  HttpClient get _httpClient {
    return _client ??= _httpClientFactory(
      expectedFingerprintHex: fingerprint,
      connectionTimeout: DropLinkConstants.apiTimeout,
    );
  }

  Uri _uri(String path, [Map<String, String>? queryParameters]) {
    return Uri(
      scheme: 'https',
      host: host,
      port: port,
      path: path,
      queryParameters: queryParameters,
    );
  }

  void close() {
    _client?.close(force: true);
    _client = null;
  }

  Future<Map<String, dynamic>> healthCheck() async {
    return _requestJson('GET', '/api/v1/health', authenticated: false);
  }

  Future<PairApiResponse> pair({
    required String sessionId,
    required String token,
    required String deviceId,
    required String deviceName,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/pair',
      authenticated: false,
      body: {
        'session_id': sessionId,
        'token': token,
        'device_id': deviceId,
        'device_name': deviceName,
        'platform': 'android',
      },
    );
    final res = PairApiResponse.fromJson(json);
    authToken = res.authToken;
    return res;
  }

  Future<PairApiResponse> reconnect({
    required String deviceId,
    required String reconnectSecret,
    String? deviceName,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/reconnect',
      authenticated: false,
      body: {
        'device_id': deviceId,
        'reconnect_secret': reconnectSecret,
        if (deviceName != null && deviceName.isNotEmpty)
          'device_name': deviceName,
      },
    );
    final res = PairApiResponse.fromJson(json);
    authToken = res.authToken;
    return res;
  }

  Future<Map<String, dynamic>> getSession() async {
    return _requestJson('GET', '/api/v1/session');
  }

  Future<void> revokeDevice(String deviceId) async {
    await _requestJson('DELETE', '/api/v1/devices/$deviceId');
  }

  Future<TransferItem> createTransfer({
    required String fileName,
    required int fileSize,
    required TransferDirection direction,
    String? mimeType,
    String? sha256Hex,
    String? relativePath,
    String? ruleId,
  }) async {
    final json = await _requestJson(
      'POST',
      '/api/v1/transfers',
      body: {
        'file_name': fileName,
        'file_size': fileSize,
        'direction': direction.name,
        if (mimeType != null && mimeType.isNotEmpty) 'mime_type': mimeType,
        if (sha256Hex != null && sha256Hex.isNotEmpty) 'sha256': sha256Hex,
        if (relativePath != null && relativePath.isNotEmpty)
          'relative_path': relativePath,
        if (ruleId != null && ruleId.isNotEmpty) 'rule_id': ruleId,
      },
    );
    return _extractTransfer(json);
  }

  Future<List<TransferItem>> listTransfers() async {
    final request = await _openRequest('GET', '/api/v1/transfers');
    final response = await request.close().timeout(DropLinkConstants.apiTimeout);
    final bodyText = await utf8.decodeStream(response);
    _throwIfError(response.statusCode, bodyText);
    final decoded = jsonDecode(bodyText);
    final List<dynamic> list;
    if (decoded is List<dynamic>) {
      list = decoded;
    } else if (decoded is Map<String, dynamic> &&
        decoded['transfers'] is List<dynamic>) {
      list = decoded['transfers'] as List<dynamic>;
    } else {
      list = const [];
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(TransferItem.fromJson)
        .toList();
  }

  Future<TransferItem> getTransfer(String transferId) async {
    final json = await _requestJson('GET', '/api/v1/transfers/$transferId');
    return _extractTransfer(json);
  }

  Future<TransferItem> cancelTransfer(String transferId) async {
    final json =
        await _requestJson('POST', '/api/v1/transfers/$transferId/cancel');
    return _extractTransfer(json);
  }

  Future<TransferItem> retryTransfer(String transferId) async {
    final json =
        await _requestJson('POST', '/api/v1/transfers/$transferId/retry');
    return _extractTransfer(json);
  }

  Future<TransferItem> pauseTransfer(String transferId) async {
    final json =
        await _requestJson('POST', '/api/v1/transfers/$transferId/pause');
    return _extractTransfer(json);
  }

  Future<TransferItem> resumeTransfer(String transferId) async {
    final json =
        await _requestJson('POST', '/api/v1/transfers/$transferId/resume');
    return _extractTransfer(json);
  }

  Future<Map<String, dynamic>> getClipboard() async {
    return _requestJson('GET', '/api/v1/clipboard');
  }

  Future<Map<String, dynamic>> postClipboard(String text) async {
    return _requestJson(
      'POST',
      '/api/v1/clipboard',
      body: {'content_type': 'text', 'text': text},
    );
  }

  Future<Map<String, dynamic>> postClipboardImage(
    String imageBase64, {
    String mimeType = 'image/png',
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/clipboard',
      body: {
        'content_type': 'image',
        'image_base64': imageBase64,
        'mime_type': mimeType,
      },
    );
  }

  Future<Map<String, dynamic>> getSyncManifest({String? ruleId}) async {
    final path = ruleId != null && ruleId.isNotEmpty
        ? '/api/v1/sync/manifest?rule_id=${Uri.encodeQueryComponent(ruleId)}'
        : '/api/v1/sync/manifest';
    return _requestJson('GET', path);
  }

  Future<Map<String, dynamic>> upsertSyncRule({
    String? ruleId,
    String? localDir,
    required String remoteLabel,
    String? remoteUri,
    String direction = 'android_to_windows',
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/sync/rules',
      body: {
        'rule_id': ?ruleId,
        if (localDir != null && localDir.isNotEmpty) 'local_dir': localDir,
        'remote_label': remoteLabel,
        if (remoteUri != null && remoteUri.isNotEmpty) 'remote_uri': remoteUri,
        'direction': direction,
      },
    );
  }

  Future<Map<String, dynamic>> toggleSyncRule(String ruleId, bool paused) async {
    return _requestJson(
      'POST',
      '/api/v1/sync/rules/$ruleId/toggle',
      body: {'paused': paused},
    );
  }

  Future<Map<String, dynamic>> deleteSyncRule(String ruleId) async {
    return _requestJson('DELETE', '/api/v1/sync/rules/$ruleId');
  }

  Future<Map<String, dynamic>> completeSyncRule(
    String ruleId, {
    required int filesSynced,
    String? error,
  }) async {
    return _requestJson(
      'POST',
      '/api/v1/sync/rules/$ruleId/complete',
      body: {
        'files_synced': filesSynced,
        'error': ?error,
      },
    );
  }

  Future<Map<String, dynamic>> postLink(String url, {String? title}) async {
    return _requestJson(
      'POST',
      '/api/v1/links',
      body: {
        'url': url,
        if (title != null && title.isNotEmpty) 'title': title,
      },
    );
  }

  Future<void> deleteTransfer(String transferId) async {
    await _requestJson('DELETE', '/api/v1/transfers/$transferId');
  }

  /// Streams upload chunks via `POST /api/v1/transfers/{id}/upload` with
  /// bounded memory and incremental SHA-256 calculation.
  Future<TransferItem> uploadTransferStream({
    required String transferId,
    required Stream<Uint8List> byteStream,
    required int totalBytes,
    int offset = 0,
    String? precomputedSha256,
    void Function(int bytesSent)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final request = await _httpClient
        .postUrl(_uri('/api/v1/transfers/$transferId/upload'))
        .timeout(DropLinkConstants.apiTimeout);

    _applyAuthHeader(request);
    request.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
    request.bufferOutput = false;
    final remaining = (totalBytes - offset).clamp(0, totalBytes);
    if (totalBytes >= 0) {
      request.contentLength = remaining;
    }
    if (offset > 0) {
      request.headers.set('X-Offset', offset.toString());
    }
    if (precomputedSha256 != null && precomputedSha256.isNotEmpty) {
      request.headers.set('X-File-Sha256', precomputedSha256);
    }

    final digestCapture = _DigestCaptureSink();
    final hashSink = sha256.startChunkedConversion(digestCapture);
    var sent = offset;
    var bytesSinceFlush = 0;

    try {
      await for (final chunk in byteStream) {
        if (isCancelled != null && isCancelled()) {
          request.abort(const TransferCancelledException());
          throw const TransferCancelledException();
        }
        if (chunk.isEmpty) continue;
        hashSink.add(chunk);
        request.add(chunk);
        sent += chunk.length;
        bytesSinceFlush += chunk.length;
        if (bytesSinceFlush >= DropLinkConstants.safWriteCoalesceBytes) {
          await request.flush();
          bytesSinceFlush = 0;
        }
        onProgress?.call(sent);
      }
      hashSink.close();
      await request.flush();
    } catch (e) {
      if (e is TransferCancelledException) rethrow;
      if (isCancelled != null && isCancelled()) {
        request.abort(const TransferCancelledException());
        throw const TransferCancelledException();
      }
      request.abort(e);
      rethrow;
    }

    final response = await request.close();
    final bodyText = await utf8.decodeStream(response);
    _throwIfError(response.statusCode, bodyText);

    final decoded = jsonDecode(bodyText) as Map<String, dynamic>;
    final item = _extractTransfer(decoded);
    final localSha256 = digestCapture.digest?.toString();
    if (offset == 0 &&
        localSha256 != null &&
        item.sha256 != null &&
        item.sha256!.isNotEmpty &&
        item.sha256!.toLowerCase() != localSha256.toLowerCase()) {
      throw ChecksumMismatchException(
        expected: localSha256,
        actual: item.sha256!,
      );
    }
    return item;
  }

  /// Streams download chunks from `GET /api/v1/transfers/{id}/download`.
  ///
  /// Supports HTTP `Range` when [startOffset] > 0. Returns computed SHA-256 hex
  /// when downloading from byte 0.
  Future<String?> downloadTransferStream({
    required String transferId,
    required Future<void> Function(Uint8List chunk) onChunk,
    int startOffset = 0,
    void Function(DownloadHeaders headers)? onHeaders,
    void Function(int bytesReceived)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final request = await _httpClient
        .getUrl(_uri('/api/v1/transfers/$transferId/download'))
        .timeout(DropLinkConstants.apiTimeout);

    _applyAuthHeader(request);
    if (startOffset > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$startOffset-');
    }

    final response = await request.close().timeout(DropLinkConstants.apiTimeout);
    if (response.statusCode != HttpStatus.ok &&
        response.statusCode != HttpStatus.partialContent) {
      final errBody = await utf8.decodeStream(response);
      _throwIfError(response.statusCode, errBody);
    }

    final isPartial = response.statusCode == HttpStatus.partialContent;
    final acceptRanges =
        response.headers.value(HttpHeaders.acceptRangesHeader) == 'bytes';
    final serverSha256 = response.headers.value('x-file-sha256');
    final contentLenHeader = response.headers.value(HttpHeaders.contentLengthHeader);
    final parsedContentLength =
        contentLenHeader != null ? int.tryParse(contentLenHeader) : null;

    onHeaders?.call(
      DownloadHeaders(
        statusCode: response.statusCode,
        supportsRange: acceptRanges || isPartial,
        contentLength: parsedContentLength,
        fileSha256: serverSha256,
      ),
    );

    final effectiveStart = isPartial ? startOffset : 0;
    final digestCapture = _DigestCaptureSink();
    final hashSink =
        effectiveStart == 0 ? sha256.startChunkedConversion(digestCapture) : null;

    var received = effectiveStart;
    final coalesceBuilder = BytesBuilder(copy: false);

    Future<void> flushCoalesced() async {
      if (coalesceBuilder.isEmpty) return;
      final buffered = coalesceBuilder.takeBytes();
      await onChunk(buffered);
    }

    await for (final chunk in response) {
      if (isCancelled != null && isCancelled()) {
        coalesceBuilder.clear();
        throw const TransferCancelledException();
      }
      if (chunk.isEmpty) continue;
      final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      hashSink?.add(bytes);
      coalesceBuilder.add(bytes);
      received += bytes.length;
      if (coalesceBuilder.length >= DropLinkConstants.safWriteCoalesceBytes) {
        await flushCoalesced();
      }
      onProgress?.call(received);
    }

    await flushCoalesced();

    hashSink?.close();
    final computedSha256 = digestCapture.digest?.toString();
    if (effectiveStart == 0 &&
        serverSha256 != null &&
        serverSha256.isNotEmpty &&
        computedSha256 != null &&
        computedSha256.toLowerCase() != serverSha256.toLowerCase()) {
      throw ChecksumMismatchException(
        expected: serverSha256.toLowerCase(),
        actual: computedSha256.toLowerCase(),
      );
    }
    return computedSha256;
  }

  Future<HttpClientRequest> _openRequest(
    String method,
    String path, {
    bool authenticated = true,
  }) async {
    final uri = _uri(path);
    final HttpClientRequest request;
    switch (method) {
      case 'GET':
        request = await _httpClient.getUrl(uri);
      case 'POST':
        request = await _httpClient.postUrl(uri);
      case 'DELETE':
        request = await _httpClient.deleteUrl(uri);
      default:
        request = await _httpClient.openUrl(method, uri);
    }
    if (authenticated) {
      _applyAuthHeader(request);
    }
    return request;
  }

  void _applyAuthHeader(HttpClientRequest request) {
    final token = authToken;
    if (token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    bool authenticated = true,
    Map<String, dynamic>? body,
  }) async {
    try {
      final request = await _openRequest(
        method,
        path,
        authenticated: authenticated,
      ).timeout(DropLinkConstants.apiTimeout);
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response =
          await request.close().timeout(DropLinkConstants.apiTimeout);
      final bodyText = await utf8.decodeStream(response);
      _throwIfError(response.statusCode, bodyText);
      if (bodyText.trim().isEmpty) return const {};
      final decoded = jsonDecode(bodyText);
      if (decoded is Map<String, dynamic>) return decoded;
      return {'data': decoded};
    } on HandshakeException catch (e) {
      throw CertificatePinningException(
        'TLS certificate verification failed: ${e.message}',
      );
    } on SocketException catch (e) {
      throw DropLinkException(
        code: 'network_error',
        message: 'Could not reach Windows host at $host:$port (${e.message})',
      );
    } on TimeoutException {
      throw DropLinkException(
        code: 'timeout',
        message:
            'Timed out connecting to $host:$port. Check Windows Defender Firewall (click "Allow in Firewall" in AmrolDrop), pause any active VPN on Windows or Android, and verify the phone is on the laptop Hotspot Wi-Fi.',
      );
    }
  }

  TransferItem _extractTransfer(Map<String, dynamic> json) {
    final raw = json['transfer'];
    if (raw is Map<String, dynamic>) {
      return TransferItem.fromJson(raw);
    }
    return TransferItem.fromJson(json);
  }

  void _throwIfError(int statusCode, String bodyText) {
    if (statusCode >= 200 && statusCode < 300) return;
    String code = 'http_$statusCode';
    String message = 'Request failed with HTTP $statusCode';
    Object? details;
    try {
      final decoded = jsonDecode(bodyText);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          code = err['code'] as String? ?? code;
          message = err['message'] as String? ?? message;
          details = err['details'];
        } else if (decoded['message'] is String) {
          message = decoded['message'] as String;
        }
      }
    } catch (_) {
      if (bodyText.trim().isNotEmpty) {
        message = bodyText.trim();
      }
    }
    throw DropLinkException(
      code: code,
      message: message,
      details: details,
      statusCode: statusCode,
    );
  }
}
