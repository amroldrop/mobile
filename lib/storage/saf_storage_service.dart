import 'dart:async';
import 'package:flutter/services.dart';

import '../core/constants.dart';

class SafDirectory {
  const SafDirectory({
    required this.treeUri,
    required this.displayName,
  });

  final String treeUri;
  final String displayName;
}

class SafWriteHandle {
  const SafWriteHandle({
    required this.handleId,
    required this.documentUri,
    required this.fileName,
  });

  final String handleId;
  final String documentUri;
  final String fileName;
}

class SafDocumentInfo {
  const SafDocumentInfo({
    required this.uri,
    required this.fileName,
    this.sizeBytes,
    this.mimeType,
  });

  final String uri;
  final String fileName;
  final int? sizeBytes;
  final String? mimeType;
}

class SafReadHandle {
  const SafReadHandle({
    required this.handleId,
    required this.info,
  });

  final String handleId;
  final SafDocumentInfo info;
}

/// Dart interface to Android's Storage Access Framework (`SafStorageHandler.kt`).
class SafStorageService {
  SafStorageService({MethodChannel? channel})
      : _channel = channel ??
            const MethodChannel(DropLinkConstants.safMethodChannelName);

  final MethodChannel _channel;

  Future<SafDirectory?> pickDestinationFolder() async {
    final result = await _channel.invokeMapMethod<String, dynamic>('pickTree');
    if (result == null) return null;
    final treeUri = result['treeUri'] as String?;
    if (treeUri == null || treeUri.isEmpty) return null;
    return SafDirectory(
      treeUri: treeUri,
      displayName: result['displayName'] as String? ?? 'Selected Folder',
    );
  }

  Future<bool> hasFolderPermission(String treeUri) async {
    final ok = await _channel.invokeMethod<bool>(
      'hasTreePermission',
      {'treeUri': treeUri},
    );
    return ok ?? false;
  }

  Future<void> releaseFolderPermission(String treeUri) async {
    await _channel.invokeMethod<void>(
      'releaseTreePermission',
      {'treeUri': treeUri},
    );
  }

  Future<List<Map<String, dynamic>>> listTreeFiles(String treeUri) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
      'listTreeFiles',
      {'treeUri': treeUri},
    );
    if (raw == null) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  }

  Future<int?> getAvailableSpaceBytes(String? treeUri) async {
    try {
      return await _channel.invokeMethod<int>(
        'getAvailableSpaceBytes',
        {'treeUri': treeUri},
      );
    } on MissingPluginException {
      return null;
    }
  }

  Future<SafWriteHandle> openOutputFile({
    required String treeUri,
    required String fileName,
    String mimeType = 'application/octet-stream',
  }) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'openOutputFile',
      {
        'treeUri': treeUri,
        'fileName': fileName,
        'mimeType': mimeType,
      },
    );
    if (result == null) {
      throw StateError('SAF openOutputFile returned null');
    }
    return SafWriteHandle(
      handleId: result['handleId'] as String,
      documentUri: result['documentUri'] as String,
      fileName: result['fileName'] as String,
    );
  }

  Future<void> writeChunk(String handleId, Uint8List bytes) async {
    await _channel.invokeMethod<void>(
      'writeChunk',
      {'handleId': handleId, 'bytes': bytes},
    );
  }

  Future<String?> closeOutputFile(String handleId) async {
    return _channel.invokeMethod<String>(
      'closeOutputFile',
      {'handleId': handleId},
    );
  }

  Future<void> abortOutputFile(String handleId) async {
    await _channel.invokeMethod<void>(
      'abortOutputFile',
      {'handleId': handleId},
    );
  }

  Future<SafDocumentInfo> getDocumentInfo(String uri) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'getDocumentInfo',
      {'uri': uri},
    );
    if (result == null) {
      throw StateError('SAF getDocumentInfo returned null');
    }
    return SafDocumentInfo(
      uri: result['uri'] as String? ?? uri,
      fileName: result['fileName'] as String? ?? 'file',
      sizeBytes: (result['sizeBytes'] as num?)?.toInt(),
      mimeType: result['mimeType'] as String?,
    );
  }

  Future<SafReadHandle> openInputUri(String uri) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'openInputUri',
      {'uri': uri},
    );
    if (result == null) {
      throw StateError('SAF openInputUri returned null');
    }
    return SafReadHandle(
      handleId: result['handleId'] as String,
      info: SafDocumentInfo(
        uri: result['uri'] as String? ?? uri,
        fileName: result['fileName'] as String? ?? 'file',
        sizeBytes: (result['sizeBytes'] as num?)?.toInt(),
        mimeType: result['mimeType'] as String?,
      ),
    );
  }

  Future<Uint8List?> readChunk(
    String handleId, {
    int maxBytes = DropLinkConstants.transferChunkSizeBytes,
  }) async {
    return _channel.invokeMethod<Uint8List>(
      'readChunk',
      {'handleId': handleId, 'maxBytes': maxBytes},
    );
  }

  Future<void> closeInputUri(String handleId) async {
    await _channel.invokeMethod<void>(
      'closeInputUri',
      {'handleId': handleId},
    );
  }

  /// Streams a `content://` URI in bounded chunks via Android ContentResolver
  /// without copying the file to app cache or loading it into RAM.
  Stream<Uint8List> streamInputUri(
    String uri, {
    int chunkSize = DropLinkConstants.transferChunkSizeBytes,
  }) async* {
    final handle = await openInputUri(uri);
    try {
      while (true) {
        final chunk = await readChunk(handle.handleId, maxBytes: chunkSize);
        if (chunk == null || chunk.isEmpty) {
          break;
        }
        yield chunk;
      }
    } finally {
      await closeInputUri(handle.handleId);
    }
  }
}
