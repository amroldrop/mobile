import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';

import '../core/constants.dart';
import '../core/errors.dart';
import '../core/formatters.dart';
import '../models/transfer_item.dart';
import '../models/ws_event.dart';
import '../networking/droplink_api_client.dart';
import '../pairing/pairing_controller.dart';
import '../storage/saf_storage_service.dart';
import 'transfer_metrics.dart';

/// Represents a local file selected on Android for streaming upload.
class UploadSourceFile {
  const UploadSourceFile({
    required this.fileName,
    required this.fileSize,
    required this.uriString,
    this.localFilePath,
    this.mimeType,
    this.relativePath,
    this.ruleId,
  });

  final String fileName;
  final int fileSize;
  final String uriString;
  final String? localFilePath;
  final String? mimeType;
  final String? relativePath;
  final String? ruleId;
}

/// Manages bidirectional streaming file transfers, progress/speed/ETA,
/// cancellation, retry, and SAF persistence for incoming files.
class TransferController extends ChangeNotifier {
  TransferController({
    required PairingController pairingController,
    required this._safStorage,
    String? Function()? getSafTreeUri,
    this._onNotice,
  })  : _pairing = pairingController,
        _getSafTreeUri = getSafTreeUri ?? (() => null) {
    _wsSub = _pairing.events.listen(_handleWsEvent);
  }

  final PairingController _pairing;
  final SafStorageService _safStorage;
  final String? Function() _getSafTreeUri;
  final void Function(String message)? _onNotice;

  StreamSubscription<DropLinkWsEvent>? _wsSub;

  final List<TransferItem> _transfers = [];
  final Map<String, UploadSourceFile> _uploadSources = {};
  final Set<String> _cancelledIds = {};
  final Set<String> _pausedIds = {};
  final Set<String> _activeDownloadIds = {};
  bool _isUploadingQueue = false;
  final List<({String transferId, UploadSourceFile source})> _pendingUploads = [];

  String? _latestClipboardText;
  String? _latestClipboardSource;
  final List<({String url, String? title, String source})> _sharedLinks = [];

  String? get latestClipboardText => _latestClipboardText;
  String? get latestClipboardSource => _latestClipboardSource;
  List<({String url, String? title, String source})> get sharedLinks =>
      List.unmodifiable(_sharedLinks);

  List<TransferItem> get transfers => List.unmodifiable(_transfers);

  List<TransferItem> get activeTransfers =>
      _transfers.where((t) => t.isActive).toList();

  List<TransferItem> get recentTransfers =>
      _transfers.where((t) => t.isTerminal).toList();

  DropLinkApiClient? get _api => _pairing.apiClient;

  Future<void> syncFromServer() async {
    final api = _api;
    if (api == null) return;
    try {
      final remote = await api.listTransfers();
      for (final item in remote) {
        _upsertTransfer(item);
        if (item.direction == TransferDirection.download &&
            item.status == TransferStatus.pending &&
            !_activeDownloadIds.contains(item.transferId) &&
            !_cancelledIds.contains(item.transferId)) {
          unawaited(_startIncomingDownload(item));
        }
      }
      _syncPairingTransferState();
      notifyListeners();
    } catch (_) {
      // Non-fatal if host is temporarily unreachable
    }
  }

  Future<void> enqueueUploads(List<UploadSourceFile> files) async {
    final api = _api;
    if (api == null) {
      throw const DropLinkException(
        code: 'not_connected',
        message: 'Connect to a Windows PC before sending files',
      );
    }

    for (final file in files) {
      final sanitizedName = sanitizeFileName(file.fileName);
      final mime = file.mimeType ??
          lookupMimeType(sanitizedName) ??
          'application/octet-stream';
      final created = await api.createTransfer(
        fileName: sanitizedName,
        fileSize: file.fileSize,
        direction: TransferDirection.upload,
        mimeType: mime,
        relativePath: file.relativePath,
        ruleId: file.ruleId,
      );
      final enriched = created.copyWith(localSourceUri: file.uriString);
      _uploadSources[enriched.transferId] = file;
      _upsertTransfer(enriched);
      _pendingUploads.add((transferId: enriched.transferId, source: file));
    }
    _syncPairingTransferState();
    notifyListeners();

    if (!_isUploadingQueue) {
      unawaited(_drainUploadQueue());
    }
  }

  Future<void> _drainUploadQueue() async {
    if (_isUploadingQueue) return;
    _isUploadingQueue = true;
    try {
      while (_pendingUploads.isNotEmpty) {
        final next = _pendingUploads.removeAt(0);
        await _executeUpload(next.transferId, next.source);
      }
    } finally {
      _isUploadingQueue = false;
      _syncPairingTransferState();
      notifyListeners();
    }
  }

  Future<void> _executeUpload(String transferId, UploadSourceFile source) async {
    final api = _api;
    if (api == null) {
      _markFailed(transferId, 'Disconnected from Windows PC');
      return;
    }
    if (_cancelledIds.contains(transferId)) {
      _markCancelled(transferId);
      return;
    }
    if (_pausedIds.contains(transferId)) {
      return;
    }

    final metrics = TransferSpeedCalculator();
    var lastNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);

    _updateTransfer(
      transferId,
      (t) => t.copyWith(
        status: TransferStatus.transferring,
        clearError: true,
      ),
    );
    _syncPairingTransferState();
    notifyListeners();

    try {
      final stream = _openUploadByteStream(source);
      final result = await api.uploadTransferStream(
        transferId: transferId,
        byteStream: stream,
        totalBytes: source.fileSize,
        isCancelled: () =>
            _cancelledIds.contains(transferId) || _pausedIds.contains(transferId),
        onProgress: (sent) {
          final now = DateTime.now();
          if (now.difference(lastNotifyAt).inMilliseconds >=
                  DropLinkConstants.progressEmitIntervalMs ||
              sent >= source.fileSize) {
            lastNotifyAt = now;
            final calc = metrics.update(
              bytesTransferred: sent,
              totalBytes: source.fileSize,
            );
            _updateTransfer(
              transferId,
              (t) => t.copyWith(
                status: TransferStatus.transferring,
                bytesTransferred: sent,
                speedBytesPerSec: calc.speedBytesPerSec,
                etaSeconds: calc.etaSeconds,
              ),
            );
            notifyListeners();
          }
        },
      );

      _upsertTransfer(
        result.copyWith(
          localSourceUri: source.uriString,
          status: result.status == TransferStatus.pending
              ? TransferStatus.completed
              : result.status,
          bytesTransferred: source.fileSize,
          clearEta: true,
        ),
      );
    } on TransferCancelledException {
      if (_pausedIds.contains(transferId)) {
        _markPaused(transferId);
      } else {
        _markCancelled(transferId);
      }
    } catch (e) {
      final msg = e is DropLinkException ? e.message : e.toString();
      _markFailed(transferId, msg);
    } finally {
      _syncPairingTransferState();
      notifyListeners();
    }
  }

  Stream<Uint8List> _openUploadByteStream(UploadSourceFile source) {
    final path = source.localFilePath;
    if (path != null && path.isNotEmpty) {
      final file = File(path);
      return file.openRead().map(
            (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
          );
    }
    if (source.uriString.startsWith('content://')) {
      return _safStorage.streamInputUri(
        source.uriString,
        chunkSize: DropLinkConstants.transferChunkSizeBytes,
      );
    }
    final parsed = Uri.tryParse(source.uriString);
    if (parsed != null && parsed.scheme == 'file') {
      return File(parsed.toFilePath()).openRead().map(
            (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
          );
    }
    throw DropLinkException(
      code: 'unreadable_source',
      message: 'Cannot open stream for ${source.fileName}',
    );
  }

  Future<void> _startIncomingDownload(TransferItem item) async {
    final transferId = item.transferId;
    if (_activeDownloadIds.contains(transferId) ||
        _cancelledIds.contains(transferId)) {
      return;
    }

    final api = _api;
    if (api == null) return;

    final treeUri = _getSafTreeUri();
    if (treeUri == null || treeUri.isEmpty) {
      _updateTransfer(
        transferId,
        (t) => t.copyWith(
          status: TransferStatus.failed,
          errorMessage: 'Select a Receive Folder in DropLink to save incoming files.',
        ),
      );
      _onNotice?.call(
        'Incoming file "${item.fileName}" paused: choose a Receive Folder first.',
      );
      notifyListeners();
      return;
    }

    final hasPerm = await _safStorage.hasFolderPermission(treeUri);
    if (!hasPerm) {
      _updateTransfer(
        transferId,
        (t) => t.copyWith(
          status: TransferStatus.failed,
          errorMessage: 'Receive folder permission expired. Please pick the folder again.',
        ),
      );
      notifyListeners();
      return;
    }

    if (item.fileSize > 0) {
      final available = await _safStorage.getAvailableSpaceBytes(treeUri);
      if (available != null && available < item.fileSize) {
        _markFailed(
          transferId,
          'Not enough free space (${formatBytes(available)} free, need ${formatBytes(item.fileSize)})',
        );
        notifyListeners();
        return;
      }
    }

    _activeDownloadIds.add(transferId);
    SafWriteHandle? writeHandle;
    final metrics = TransferSpeedCalculator();
    var lastNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);

    try {
      final mime = item.mimeType ??
          lookupMimeType(item.fileName) ??
          'application/octet-stream';
      writeHandle = await _safStorage.openOutputFile(
        treeUri: treeUri,
        fileName: item.fileName,
        mimeType: mime,
      );

      _updateTransfer(
        transferId,
        (t) => t.copyWith(
          status: TransferStatus.transferring,
          fileName: writeHandle!.fileName,
          clearError: true,
        ),
      );
      _syncPairingTransferState();
      notifyListeners();

      final computedSha256 = await api.downloadTransferStream(
        transferId: transferId,
        isCancelled: () => _cancelledIds.contains(transferId),
        onChunk: (chunk) => _safStorage.writeChunk(writeHandle!.handleId, chunk),
        onProgress: (received) {
          final now = DateTime.now();
          if (now.difference(lastNotifyAt).inMilliseconds >=
                  DropLinkConstants.progressEmitIntervalMs ||
              (item.fileSize > 0 && received >= item.fileSize)) {
            lastNotifyAt = now;
            final calc = metrics.update(
              bytesTransferred: received,
              totalBytes: item.fileSize,
            );
            _updateTransfer(
              transferId,
              (t) => t.copyWith(
                status: TransferStatus.transferring,
                bytesTransferred: received,
                speedBytesPerSec: calc.speedBytesPerSec,
                etaSeconds: calc.etaSeconds,
              ),
            );
            notifyListeners();
          }
        },
      );

      final savedUri = await _safStorage.closeOutputFile(writeHandle.handleId);
      writeHandle = null;

      _updateTransfer(
        transferId,
        (t) => t.copyWith(
          status: TransferStatus.completed,
          bytesTransferred: item.fileSize > 0 ? item.fileSize : t.bytesTransferred,
          sha256: computedSha256 ?? t.sha256,
          sha256Verified: computedSha256 != null || t.sha256Verified,
          localDestinationUri: savedUri,
          clearEta: true,
          clearError: true,
        ),
      );
    } on TransferCancelledException {
      if (writeHandle != null) {
        await _safStorage.abortOutputFile(writeHandle.handleId);
      }
      _markCancelled(transferId);
    } catch (e) {
      if (writeHandle != null) {
        await _safStorage.abortOutputFile(writeHandle.handleId);
      }
      final msg = e is DropLinkException ? e.message : e.toString();
      _markFailed(transferId, msg);
    } finally {
      _activeDownloadIds.remove(transferId);
      _syncPairingTransferState();
      notifyListeners();
    }
  }

  Future<void> resumePendingDownloadsIfReady() async {
    final treeUri = _getSafTreeUri();
    if (treeUri == null || treeUri.isEmpty) return;
    final candidates = _transfers
        .where(
          (t) =>
              t.direction == TransferDirection.download &&
              (t.status == TransferStatus.pending ||
                  (t.status == TransferStatus.failed &&
                      (t.errorMessage?.contains('Receive Folder') ?? false))),
        )
        .toList();
    for (final item in candidates) {
      unawaited(_startIncomingDownload(item));
    }
  }

  Future<void> pauseTransfer(String transferId) async {
    _pausedIds.add(transferId);
    _pendingUploads.removeWhere((p) => p.transferId == transferId);
    _markPaused(transferId);
    _syncPairingTransferState();
    notifyListeners();

    final api = _api;
    if (api != null) {
      try {
        await api.pauseTransfer(transferId);
      } catch (_) {}
    }
  }

  Future<void> resumeTransfer(String transferId) async {
    _pausedIds.remove(transferId);
    await retryTransfer(transferId);
  }

  Future<void> cancelTransfer(String transferId) async {
    _pausedIds.remove(transferId);
    _cancelledIds.add(transferId);
    _pendingUploads.removeWhere((p) => p.transferId == transferId);
    _markCancelled(transferId);
    _syncPairingTransferState();
    notifyListeners();

    final api = _api;
    if (api != null) {
      try {
        await api.cancelTransfer(transferId);
      } catch (_) {
        // Ignore if already cancelled or unreachable
      }
    }
  }

  Future<void> retryTransfer(String transferId) async {
    _cancelledIds.remove(transferId);
    final idx = _transfers.indexWhere((t) => t.transferId == transferId);
    if (idx < 0) return;
    final existing = _transfers[idx];
    final api = _api;
    if (api == null) return;

    if (existing.direction == TransferDirection.upload) {
      final source = _uploadSources[transferId];
      if (source == null) {
        _markFailed(
          transferId,
          'Original file handle unavailable. Please pick the file again.',
        );
        notifyListeners();
        return;
      }
      try {
        await api.retryTransfer(transferId);
      } catch (_) {
        // If server doesn't allow retrying old ID, create a new transfer
        final fresh = await api.createTransfer(
          fileName: source.fileName,
          fileSize: source.fileSize,
          direction: TransferDirection.upload,
          mimeType: source.mimeType,
        );
        _uploadSources[fresh.transferId] = source;
        _transfers.removeAt(idx);
        _upsertTransfer(fresh.copyWith(localSourceUri: source.uriString));
        _pendingUploads.add((transferId: fresh.transferId, source: source));
        unawaited(_drainUploadQueue());
        notifyListeners();
        return;
      }
      _pendingUploads.add((transferId: transferId, source: source));
      unawaited(_drainUploadQueue());
      notifyListeners();
    } else {
      try {
        final refreshed = await api.retryTransfer(transferId);
        _upsertTransfer(refreshed);
        unawaited(_startIncomingDownload(refreshed));
      } catch (_) {
        unawaited(_startIncomingDownload(existing));
      }
    }
  }

  Future<void> removeTransfer(String transferId) async {
    _transfers.removeWhere((t) => t.transferId == transferId);
    _uploadSources.remove(transferId);
    notifyListeners();
    final api = _api;
    if (api != null) {
      try {
        await api.deleteTransfer(transferId);
      } catch (_) {
      }
    }
  }

  void clearCompleted() {
    _transfers.removeWhere((t) => t.isTerminal);
    notifyListeners();
  }

  void _handleWsEvent(DropLinkWsEvent event) {
    if (event.type == DropLinkEventType.clipboardUpdated) {
      final text = event.data['text'] as String?;
      final source = event.data['sourceDevice'] as String? ??
          event.data['source_device'] as String? ??
          'Windows PC';
      if (text != null && text.isNotEmpty) {
        _latestClipboardText = text;
        _latestClipboardSource = source;
        notifyListeners();
      }
      return;
    }
    if (event.type == DropLinkEventType.linkShared) {
      final url = event.data['url'] as String?;
      final title = event.data['title'] as String?;
      final source = event.data['sourceDevice'] as String? ??
          event.data['source_device'] as String? ??
          'Windows PC';
      if (url != null && url.isNotEmpty) {
        _sharedLinks.insert(0, (url: url, title: title, source: source));
        if (_sharedLinks.length > 50) _sharedLinks.removeLast();
        notifyListeners();
      }
      return;
    }

    final item = event.transferItem;
    if (item == null) return;

    // For local uploads or active local downloads, preserve local progress/URIs
    // unless server is reporting terminal completion/failure/cancellation.
    final idx = _transfers.indexWhere((t) => t.transferId == item.transferId);
    if (idx >= 0) {
      final existing = _transfers[idx];
      final isLocalActive =
          existing.direction == TransferDirection.upload && existing.isActive ||
              _activeDownloadIds.contains(item.transferId);
      if (isLocalActive && event.type == DropLinkEventType.transferProgress) {
        return;
      }
      _transfers[idx] = item.copyWith(
        localSourceUri: existing.localSourceUri,
        localDestinationUri: existing.localDestinationUri,
        sha256Verified: item.sha256Verified || existing.sha256Verified,
      );
    } else {
      _upsertTransfer(item);
    }

    if (event.type == DropLinkEventType.transferStarted &&
        item.direction == TransferDirection.download &&
        !_activeDownloadIds.contains(item.transferId)) {
      unawaited(_startIncomingDownload(item));
    }

    if (event.type == DropLinkEventType.transferCancelled) {
      _cancelledIds.add(item.transferId);
    }

    _syncPairingTransferState();
    notifyListeners();
  }

  void _upsertTransfer(TransferItem item) {
    final idx = _transfers.indexWhere((t) => t.transferId == item.transferId);
    if (idx >= 0) {
      final prev = _transfers[idx];
      _transfers[idx] = item.copyWith(
        localSourceUri: item.localSourceUri ?? prev.localSourceUri,
        localDestinationUri:
            item.localDestinationUri ?? prev.localDestinationUri,
      );
    } else {
      _transfers.insert(0, item);
    }
  }

  void _updateTransfer(
    String transferId,
    TransferItem Function(TransferItem current) transform,
  ) {
    final idx = _transfers.indexWhere((t) => t.transferId == transferId);
    if (idx >= 0) {
      _transfers[idx] = transform(_transfers[idx]);
    }
  }

  void _markCancelled(String transferId) {
    _updateTransfer(
      transferId,
      (t) => t.copyWith(
        status: TransferStatus.cancelled,
        speedBytesPerSec: 0,
        clearEta: true,
        clearError: true,
      ),
    );
  }

  void _markPaused(String transferId) {
    _updateTransfer(
      transferId,
      (t) => t.copyWith(
        status: TransferStatus.paused,
        speedBytesPerSec: 0,
        clearEta: true,
        clearError: true,
      ),
    );
  }

  void _markFailed(String transferId, String message) {
    _updateTransfer(
      transferId,
      (t) => t.copyWith(
        status: TransferStatus.failed,
        speedBytesPerSec: 0,
        clearEta: true,
        errorMessage: message,
      ),
    );
  }

  void _syncPairingTransferState() {
    _pairing.setTransferring(activeTransfers.isNotEmpty);
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    super.dispose();
  }
}
