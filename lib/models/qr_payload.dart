import 'dart:convert';

import '../core/constants.dart';
import '../core/errors.dart';
import '../core/formatters.dart';

/// Canonical DropLink v1 QR pairing payload.
class QrPairingPayload {
  const QrPairingPayload({
    required this.version,
    required this.host,
    required this.port,
    required this.sessionId,
    required this.token,
    required this.fingerprint,
    required this.deviceName,
    required this.expiresAt,
    this.ssid,
    this.passphrase,
  });

  final int version;
  final String host;
  final int port;
  final String sessionId;
  final String token;
  final String fingerprint;
  final String deviceName;
  final int expiresAt;
  final String? ssid;
  final String? passphrase;

  bool isExpiredAt(DateTime now) {
    final nowSeconds = now.toUtc().millisecondsSinceEpoch ~/ 1000;
    return expiresAt <= nowSeconds;
  }

  /// Parses and validates a raw QR JSON string against DropLink v1 rules.
  factory QrPairingPayload.parse(String rawJson, {DateTime? now}) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty || trimmed.length > DropLinkConstants.maxQrPayloadLength) {
      throw const QrValidationException('QR payload is empty or too large');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const QrValidationException('QR payload is not valid JSON');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const QrValidationException('QR payload must be a JSON object');
    }

    final version = decoded['version'];
    if (version is! int || version != DropLinkConstants.protocolVersion) {
      throw QrValidationException(
        'Unsupported protocol version: $version',
        code: 'unsupported_version',
      );
    }

    final host = decoded['host'];
    if (host is! String || !_isValidHost(host)) {
      throw const QrValidationException(
        'Invalid or missing host address in QR payload',
        code: 'invalid_host',
      );
    }

    final port = decoded['port'];
    if (port is! int || port < 1 || port > 65535) {
      throw const QrValidationException(
        'Invalid port in QR payload (must be 1..65535)',
        code: 'invalid_port',
      );
    }

    final sessionId = _requireNonEmptyString(decoded['session_id'], 'session_id');
    final token = _requireNonEmptyString(decoded['token'], 'token');
    final deviceName = _requireNonEmptyString(decoded['device_name'], 'device_name');
    final fingerprint = _requireNonEmptyString(decoded['fingerprint'], 'fingerprint');

    if (!isValidSha256Hex(fingerprint)) {
      throw const QrValidationException(
        'Invalid TLS fingerprint format (expected 64 lowercase hex characters)',
        code: 'invalid_fingerprint',
      );
    }

    final expiresAt = decoded['expires_at'];
    if (expiresAt is! int || expiresAt <= 0) {
      throw const QrValidationException(
        'Invalid expires_at timestamp in QR payload',
        code: 'invalid_expiry',
      );
    }

    final rawSsid = decoded['ssid'];
    final ssid = rawSsid is String && rawSsid.trim().isNotEmpty
        ? rawSsid.trim()
        : null;
    final rawPass = decoded['passphrase'];
    final passphrase = rawPass is String && rawPass.trim().isNotEmpty
        ? rawPass.trim()
        : null;

    final payload = QrPairingPayload(
      version: version,
      host: host.trim(),
      port: port,
      sessionId: sessionId,
      token: token,
      fingerprint: fingerprint,
      deviceName: deviceName,
      expiresAt: expiresAt,
      ssid: ssid,
      passphrase: passphrase,
    );

    final referenceTime = now ?? DateTime.now();
    if (payload.isExpiredAt(referenceTime)) {
      throw const QrValidationException(
        'This QR pairing code has expired. Generate a new QR code on your PC.',
        code: 'qr_expired',
      );
    }

    return payload;
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'host': host,
        'port': port,
        'session_id': sessionId,
        'token': token,
        'fingerprint': fingerprint,
        'device_name': deviceName,
        'expires_at': expiresAt,
        if (ssid != null) 'ssid': ssid,
        if (passphrase != null) 'passphrase': passphrase,
      };

  static String _requireNonEmptyString(Object? value, String field) {
    if (value is! String || value.trim().isEmpty) {
      throw QrValidationException('Missing or empty field "$field"');
    }
    return value.trim();
  }

  static bool _isValidHost(String rawHost) {
    final host = rawHost.trim();
    if (host.isEmpty ||
        host.contains('://') ||
        host.contains('/') ||
        host.contains(RegExp(r'\s'))) {
      return false;
    }
    // Accept valid IPv4, IPv6, or RFC-1123 hostname
    final parsed = Uri.tryParse('https://$host:8443');
    return parsed != null && parsed.host.isNotEmpty;
  }
}
