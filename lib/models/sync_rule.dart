/// Automated folder sync rule shared between Windows and Android.
class FolderSyncRule {
  const FolderSyncRule({
    required this.ruleId,
    required this.localDir,
    required this.remoteLabel,
    required this.direction,
    required this.enabled,
    required this.paused,
    this.remoteUri,
    this.lastSyncAt,
    this.filesSynced = 0,
    this.lastError,
  });

  final String ruleId;
  final String localDir;
  final String remoteLabel;
  final String? remoteUri;
  final String direction;
  final bool enabled;
  final bool paused;
  final int? lastSyncAt;
  final int filesSynced;
  final String? lastError;

  factory FolderSyncRule.fromJson(Map<String, dynamic> json) {
    return FolderSyncRule(
      ruleId: (json['ruleId'] ?? json['rule_id'] ?? '') as String,
      localDir: (json['localDir'] ?? json['local_dir'] ?? '') as String,
      remoteLabel: (json['remoteLabel'] ?? json['remote_label'] ?? '') as String,
      remoteUri: (json['remoteUri'] ?? json['remote_uri']) as String?,
      direction: (json['direction'] ?? 'android_to_windows') as String,
      enabled: (json['enabled'] as bool?) ?? true,
      paused: (json['paused'] as bool?) ?? false,
      lastSyncAt: ((json['lastSyncAt'] ?? json['last_sync_at']) as num?)?.toInt(),
      filesSynced: ((json['filesSynced'] ?? json['files_synced']) as num?)?.toInt() ?? 0,
      lastError: (json['lastError'] ?? json['last_error']) as String?,
    );
  }
}

class SyncManifestEntry {
  const SyncManifestEntry({
    required this.relativePath,
    required this.fileSize,
    required this.modifiedAt,
  });

  final String relativePath;
  final int fileSize;
  final int modifiedAt;

  factory SyncManifestEntry.fromJson(Map<String, dynamic> json) {
    return SyncManifestEntry(
      relativePath: (json['relativePath'] ?? json['relative_path'] ?? '') as String,
      fileSize: ((json['fileSize'] ?? json['file_size']) as num?)?.toInt() ?? 0,
      modifiedAt: ((json['modifiedAt'] ?? json['modified_at']) as num?)?.toInt() ?? 0,
    );
  }
}

class SharedFileItem {
  const SharedFileItem({
    required this.uri,
    required this.fileName,
    required this.fileSize,
    this.mimeType,
  });

  final String uri;
  final String fileName;
  final int fileSize;
  final String? mimeType;
}

enum SharedIntentKind { files, url, text }

/// Parsed payload from an Android ACTION_SEND / ACTION_SEND_MULTIPLE intent.
class SharedIntentPayload {
  const SharedIntentPayload({
    required this.kind,
    this.text,
    this.subject,
    this.files = const [],
  });

  final SharedIntentKind kind;
  final String? text;
  final String? subject;
  final List<SharedFileItem> files;

  static SharedIntentPayload? fromPlatformMap(Map<dynamic, dynamic>? raw) {
    if (raw == null) return null;
    final type = raw['type']?.toString();
    if (type == 'files') {
      final rawFiles = raw['files'];
      if (rawFiles is! List) return null;
      final items = <SharedFileItem>[];
      for (final f in rawFiles) {
        if (f is Map) {
          final uri = f['uri']?.toString() ?? '';
          if (uri.isEmpty) continue;
          items.add(SharedFileItem(
            uri: uri,
            fileName: f['fileName']?.toString() ?? 'shared_file',
            fileSize: (f['fileSize'] as num?)?.toInt() ?? 0,
            mimeType: f['mimeType']?.toString(),
          ));
        }
      }
      if (items.isEmpty) return null;
      return SharedIntentPayload(kind: SharedIntentKind.files, files: items);
    }

    if (type == 'text') {
      final text = raw['text']?.toString().trim() ?? '';
      if (text.isEmpty) return null;
      final subject = raw['subject']?.toString().trim();
      final isUrl = text.startsWith('http://') || text.startsWith('https://');
      return SharedIntentPayload(
        kind: isUrl ? SharedIntentKind.url : SharedIntentKind.text,
        text: text,
        subject: (subject != null && subject.isNotEmpty) ? subject : null,
      );
    }
    return null;
  }
}
