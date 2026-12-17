/// Transfer direction from the mobile/protocol perspective.
enum TransferDirection {
  /// Android -> Windows
  upload,

  /// Windows -> Android
  download,
}

enum TransferStatus {
  pending,
  transferring,
  paused,
  completed,
  failed,
  cancelled,
}

TransferDirection parseTransferDirection(String? raw) {
  switch (raw) {
    case 'upload':
      return TransferDirection.upload;
    case 'download':
      return TransferDirection.download;
    default:
      return TransferDirection.download;
  }
}

TransferStatus parseTransferStatus(String? raw) {
  switch (raw) {
    case 'pending':
      return TransferStatus.pending;
    case 'transferring':
      return TransferStatus.transferring;
    case 'paused':
      return TransferStatus.paused;
    case 'completed':
      return TransferStatus.completed;
    case 'failed':
      return TransferStatus.failed;
    case 'cancelled':
      return TransferStatus.cancelled;
    default:
      return TransferStatus.pending;
  }
}

/// Canonical DropLink v1 TransferItem model.
class TransferItem {
  const TransferItem({
    required this.transferId,
    required this.fileName,
    required this.fileSize,
    required this.bytesTransferred,
    required this.direction,
    required this.status,
    required this.sha256Verified,
    required this.speedBytesPerSec,
    required this.supportsRange,
    required this.createdAt,
    required this.updatedAt,
    this.mimeType,
    this.sha256,
    this.etaSeconds,
    this.errorMessage,
    this.localSourceUri,
    this.localDestinationUri,
  });

  final String transferId;
  final String fileName;
  final int fileSize;
  final int bytesTransferred;
  final String? mimeType;
  final TransferDirection direction;
  final TransferStatus status;
  final String? sha256;
  final bool sha256Verified;
  final double speedBytesPerSec;
  final int? etaSeconds;
  final bool supportsRange;
  final String? errorMessage;
  final int createdAt;
  final int updatedAt;

  /// Local Android source URI (`content://` or `file://`) kept in-memory for retry.
  final String? localSourceUri;

  /// Local Android SAF document URI once saved.
  final String? localDestinationUri;

  double get progress {
    if (status == TransferStatus.completed) return 1.0;
    if (fileSize <= 0) return 0.0;
    return (bytesTransferred / fileSize).clamp(0.0, 1.0);
  }

  bool get isActive =>
      status == TransferStatus.pending ||
      status == TransferStatus.transferring ||
      status == TransferStatus.paused;

  bool get isTerminal =>
      status == TransferStatus.completed ||
      status == TransferStatus.failed ||
      status == TransferStatus.cancelled;

  bool get canCancel => isActive;

  bool get canPause =>
      status == TransferStatus.pending || status == TransferStatus.transferring;

  bool get canResume => status == TransferStatus.paused;

  bool get canRetry =>
      status == TransferStatus.failed || status == TransferStatus.cancelled;

  TransferItem copyWith({
    String? transferId,
    String? fileName,
    int? fileSize,
    int? bytesTransferred,
    String? mimeType,
    TransferDirection? direction,
    TransferStatus? status,
    String? sha256,
    bool? sha256Verified,
    double? speedBytesPerSec,
    int? etaSeconds,
    bool clearEta = false,
    bool? supportsRange,
    String? errorMessage,
    bool clearError = false,
    int? createdAt,
    int? updatedAt,
    String? localSourceUri,
    String? localDestinationUri,
  }) {
    return TransferItem(
      transferId: transferId ?? this.transferId,
      fileName: fileName ?? this.fileName,
      fileSize: fileSize ?? this.fileSize,
      bytesTransferred: bytesTransferred ?? this.bytesTransferred,
      mimeType: mimeType ?? this.mimeType,
      direction: direction ?? this.direction,
      status: status ?? this.status,
      sha256: sha256 ?? this.sha256,
      sha256Verified: sha256Verified ?? this.sha256Verified,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      etaSeconds: clearEta ? null : (etaSeconds ?? this.etaSeconds),
      supportsRange: supportsRange ?? this.supportsRange,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      localSourceUri: localSourceUri ?? this.localSourceUri,
      localDestinationUri: localDestinationUri ?? this.localDestinationUri,
    );
  }

  factory TransferItem.fromJson(Map<String, dynamic> json) {
    return TransferItem(
      transferId: json['transfer_id'] as String? ?? '',
      fileName: json['file_name'] as String? ?? 'unknown',
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      bytesTransferred: (json['bytes_transferred'] as num?)?.toInt() ?? 0,
      mimeType: json['mime_type'] as String?,
      direction: parseTransferDirection(json['direction'] as String?),
      status: parseTransferStatus(json['status'] as String?),
      sha256: json['sha256'] as String?,
      sha256Verified: json['sha256_verified'] as bool? ?? false,
      speedBytesPerSec: (json['speed_bytes_per_sec'] as num?)?.toDouble() ?? 0.0,
      etaSeconds: (json['eta_seconds'] as num?)?.toInt(),
      supportsRange: json['supports_range'] as bool? ?? true,
      errorMessage: json['error_message'] as String?,
      createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updated_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'transfer_id': transferId,
        'file_name': fileName,
        'file_size': fileSize,
        'bytes_transferred': bytesTransferred,
        'mime_type': mimeType,
        'direction': direction.name,
        'status': status.name,
        'sha256': sha256,
        'sha256_verified': sha256Verified,
        'speed_bytes_per_sec': speedBytesPerSec,
        'eta_seconds': etaSeconds,
        'supports_range': supportsRange,
        'error_message': errorMessage,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
}
