/// Stored credentials for a paired Windows DropLink host.
class PairedCredentials {
  const PairedCredentials({
    required this.deviceId,
    required this.authToken,
    required this.reconnectSecret,
    required this.laptopName,
    required this.host,
    required this.port,
    required this.fingerprint,
    this.sessionId,
    this.expiresAt,
    this.pairedAt,
  });

  final String deviceId;
  final String authToken;
  final String reconnectSecret;
  final String laptopName;
  final String host;
  final int port;
  final String fingerprint;
  final String? sessionId;
  final int? expiresAt;
  final int? pairedAt;

  String get idKey => '${laptopName}_$fingerprint';

  bool get hasValidBaseFields =>
      deviceId.isNotEmpty &&
      authToken.isNotEmpty &&
      reconnectSecret.isNotEmpty &&
      host.isNotEmpty &&
      port > 0 &&
      port <= 65535 &&
      fingerprint.length == 64;

  PairedCredentials copyWith({
    String? deviceId,
    String? authToken,
    String? reconnectSecret,
    String? laptopName,
    String? host,
    int? port,
    String? fingerprint,
    String? sessionId,
    int? expiresAt,
    int? pairedAt,
  }) {
    return PairedCredentials(
      deviceId: deviceId ?? this.deviceId,
      authToken: authToken ?? this.authToken,
      reconnectSecret: reconnectSecret ?? this.reconnectSecret,
      laptopName: laptopName ?? this.laptopName,
      host: host ?? this.host,
      port: port ?? this.port,
      fingerprint: fingerprint ?? this.fingerprint,
      sessionId: sessionId ?? this.sessionId,
      expiresAt: expiresAt ?? this.expiresAt,
      pairedAt: pairedAt ?? this.pairedAt,
    );
  }

  factory PairedCredentials.fromJson(Map<String, dynamic> json) {
    return PairedCredentials(
      deviceId: json['device_id'] as String? ?? '',
      authToken: json['auth_token'] as String? ?? '',
      reconnectSecret: json['reconnect_secret'] as String? ?? '',
      laptopName: json['laptop_name'] as String? ?? 'Windows PC',
      host: json['host'] as String? ?? '',
      port: (json['port'] as num?)?.toInt() ?? 0,
      fingerprint: json['fingerprint'] as String? ?? '',
      sessionId: json['session_id'] as String?,
      expiresAt: (json['expires_at'] as num?)?.toInt(),
      pairedAt: (json['paired_at'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'device_id': deviceId,
        'auth_token': authToken,
        'reconnect_secret': reconnectSecret,
        'laptop_name': laptopName,
        'host': host,
        'port': port,
        'fingerprint': fingerprint,
        'session_id': sessionId,
        'expires_at': expiresAt,
        'paired_at': pairedAt,
      };
}
