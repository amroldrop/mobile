import 'dart:async';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mime/mime.dart';

import '../core/constants.dart';
import '../core/errors.dart';
import 'app_update_service.dart';

import '../core/formatters.dart';
import '../core/lifecycle_state.dart';
import '../models/app_settings.dart';
import '../models/paired_credentials.dart';
import '../models/sync_rule.dart';
import '../models/ws_event.dart';
import '../pairing/pairing_controller.dart';
import '../storage/saf_storage_service.dart';
import '../storage/secure_credential_store.dart';
import '../storage/settings_store.dart';
import '../transfer/transfer_controller.dart';

/// Top-level coordinator binding settings, SAF storage, pairing, and transfers.
class DropLinkAppController extends ChangeNotifier {
  DropLinkAppController({
    SecureCredentialStore? credentialStore,
    SettingsStore? settingsStore,
    SafStorageService? safStorage,
  })  : _settingsStore = settingsStore ?? SettingsStore(),
        _safStorage = safStorage ?? SafStorageService() {
    _pairing = PairingController(
      credentialStore: credentialStore ?? SecureCredentialStore(),
    );
    _transfers = TransferController(
      pairingController: _pairing,
      safStorage: _safStorage,
      getSafTreeUri: () => _settings.safTreeUri,
      onNotice: _setBannerNotice,
    );
    _pairing.addListener(_onChildChanged);
    _transfers.addListener(_onChildChanged);
  }

  static const _ecosystemChannel =
      MethodChannel('com.droplink.droplink/ecosystem');

  final SettingsStore _settingsStore;
  final SafStorageService _safStorage;
  final AppUpdateService _updateService = AppUpdateService();
  late final PairingController _pairing;
  late final TransferController _transfers;
  StreamSubscription<DropLinkWsEvent>? _wsEcoSub;

  AppSettings _settings = const AppSettings();
  bool _initialized = false;
  int? _availableStorageBytes;
  bool _safFolderValid = false;
  String? _noticeMessage;
  List<FolderSyncRule> _syncRules = const [];
  SharedIntentPayload? _pendingShare;
  String _appVersion = DropLinkConstants.fallbackAppVersion;
  List<String> _supportedAbis = const ['arm64-v8a', 'armeabi-v7a'];
  AppUpdateInfo? _availableUpdate;
  bool _checkingUpdate = false;

  PairingController get pairing => _pairing;
  TransferController get transfers => _transfers;
  AppSettings get settings => _settings;
  bool get initialized => _initialized;
  int? get availableStorageBytes => _availableStorageBytes;
  bool get safFolderValid => _safFolderValid;
  String? get noticeMessage => _noticeMessage;
  List<FolderSyncRule> get syncRules => List.unmodifiable(_syncRules);
  String get appVersion => _appVersion;
  AppUpdateInfo? get availableUpdate => _availableUpdate;
  bool get checkingUpdate => _checkingUpdate;

  Future<void> initialize() async {
    _settings = await _settingsStore.load();
    await _refreshSafFolderState();
    _wsEcoSub ??= _pairing.events.listen(_handleEcosystemWsEvent);
    _ecosystemChannel.setMethodCallHandler((call) async {
      if (call.method == 'onShareReceived') {
        final payload =
            SharedIntentPayload.fromPlatformMap(call.arguments as Map?);
        if (payload != null) {
          await handleIncomingShare(payload);
        }
      }
    });
    await _pairing.initialize(
      deviceName: _settings.deviceName,
      autoReconnect: _settings.autoReconnect,
    );
    if (_pairing.state.isReadyForTransfer) {
      await _transfers.syncFromServer();
      await refreshSyncRules();
    }
    _initialized = true;
    notifyListeners();

    unawaited(
      _ecosystemChannel
          .invokeMethod<dynamic>('getInitialShare')
          .then((initial) async {
            if (initial is Map) {
              final payload = SharedIntentPayload.fromPlatformMap(initial);
              if (payload != null) {
                await handleIncomingShare(payload);
              }
            }
          })
          .catchError((_) {}),
    );

    unawaited(_loadAppInfoAndCheckUpdate());
  }

  Future<void> _loadAppInfoAndCheckUpdate() async {
    try {
      final info = await _ecosystemChannel
          .invokeMapMethod<String, dynamic>('getAppInfo');
      if (info != null) {
        final v = info['version']?.toString().trim();
        if (v != null && v.isNotEmpty) _appVersion = v;
        final abis = info['supportedAbis'];
        if (abis is List) {
          _supportedAbis = abis.map((e) => e.toString()).toList();
        }
      }
    } catch (_) {}
    await checkForUpdates();
  }

  Future<AppUpdateInfo?> checkForUpdates() async {
    if (_checkingUpdate) return _availableUpdate;
    _checkingUpdate = true;
    notifyListeners();
    try {
      _availableUpdate = await _updateService.checkForUpdate(
        currentVersion: _appVersion,
        supportedAbis: _supportedAbis,
      );
      return _availableUpdate;
    } finally {
      _checkingUpdate = false;
      notifyListeners();
    }
  }

  void dismissUpdate() {
    _availableUpdate = null;
    notifyListeners();
  }

  Future<void> openUpdateDownload() async {
    final url = _availableUpdate?.downloadUrl ??
        DropLinkConstants.githubMobileReleasesUrl;
    try {
      await _ecosystemChannel.invokeMethod<void>('openUrl', {'url': url});
    } catch (_) {}
  }

  Future<void> _refreshSafFolderState() async {
    final uri = _settings.safTreeUri;
    if (uri == null || uri.isEmpty) {
      _safFolderValid = false;
      _availableStorageBytes = await _safStorage.getAvailableSpaceBytes(null);
      return;
    }
    _safFolderValid = await _safStorage.hasFolderPermission(uri);
    _availableStorageBytes = await _safStorage.getAvailableSpaceBytes(uri);
  }

  Future<bool> pickReceiveFolder() async {
    final dir = await _safStorage.pickDestinationFolder();
    if (dir == null) return false;
    _settings = _settings.copyWith(
      safTreeUri: dir.treeUri,
      safFolderName: dir.displayName,
    );
    await _settingsStore.save(_settings);
    await _refreshSafFolderState();
    notifyListeners();
    await _transfers.resumePendingDownloadsIfReady();
    return true;
  }

  Future<void> clearReceiveFolder() async {
    final existing = _settings.safTreeUri;
    if (existing != null && existing.isNotEmpty) {
      await _safStorage.releaseFolderPermission(existing);
    }
    _settings = _settings.copyWith(clearSafFolder: true);
    await _settingsStore.save(_settings);
    await _refreshSafFolderState();
    notifyListeners();
  }

  Future<void> updateDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _settings = _settings.copyWith(deviceName: trimmed);
    await _settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> updateThemeMode(ThemeMode mode) async {
    _settings = _settings.copyWith(themeMode: mode);
    await _settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> updateAutoReconnect(bool enabled) async {
    _settings = _settings.copyWith(autoReconnect: enabled);
    await _settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> updateClipboardSync(bool enabled) async {
    _settings = _settings.copyWith(clipboardSyncEnabled: enabled);
    await _settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> pairWithQrPayload(String rawPayload) async {
    await _pairing.pairFromQrJson(
      rawPayload,
      deviceName: _settings.deviceName,
    );
    if (_pairing.state.isReadyForTransfer) {
      await _transfers.syncFromServer();
    }
  }

  Future<bool> reconnect({
    String? overrideHost,
    int? overridePort,
    PairedCredentials? target,
  }) async {
    final ok = await _pairing.reconnectStored(
      deviceName: _settings.deviceName,
      overrideHost: overrideHost,
      overridePort: overridePort,
      target: target,
    );
    if (ok) {
      await _transfers.syncFromServer();
      await refreshSyncRules();
      if (_pendingShare != null) {
        final pending = _pendingShare!;
        _pendingShare = null;
        await handleIncomingShare(pending);
      }
    }
    return ok;
  }

  Future<int> pickAndSendFiles({bool mediaOnly = false}) async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: mediaOnly
          ? 'Select photos & videos to send'
          : 'Select files to send to Windows',
      type: mediaOnly ? FileType.media : FileType.any,
      androidOptions: const FilePickerAndroidOptions(
        safOptions: AndroidSAFOptions(
          grant: AndroidSAFGrant.transient,
          accessMode: AndroidSAFAccessMode.readOnly,
          persistGrant: false,
          copyToCache: false,
        ),
      ),
    );
    if (picked.isEmpty) return 0;

    final sources = <UploadSourceFile>[];
    for (final pf in picked) {
      final uriStr = pf.uri.toString();
      var name = sanitizeFileName(pf.name);
      var size = pf.lengthSync() ?? await pf.length();
      String? mime = lookupMimeType(name);

      if ((size == null || size < 0) && uriStr.startsWith('content://')) {
        try {
          final info = await _safStorage.getDocumentInfo(uriStr);
          name = sanitizeFileName(info.fileName);
          size = info.sizeBytes ?? 0;
          mime = info.mimeType ?? mime;
        } catch (_) {
          size ??= 0;
        }
      }

      sources.add(
        UploadSourceFile(
          fileName: name,
          fileSize: size ?? 0,
          uriString: uriStr,
          localFilePath: pf.path,
          mimeType: mime,
        ),
      );
    }

    await _transfers.enqueueUploads(sources);
    return sources.length;
  }

  Future<void> pushClipboardToHost() async {
    if (!_settings.clipboardSyncEnabled) {
      throw const DropLinkException(
        code: 'forbidden',
        message: 'Enable Clipboard Sync in Settings first.',
      );
    }
    final api = _pairing.apiClient;
    if (api == null) {
      throw const DropLinkException(
        code: 'not_connected',
        message: 'Connect to a Windows PC first.',
      );
    }
    final clipData = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clipData?.text?.trim() ?? '';
    if (text.isEmpty) {
      throw const DropLinkException(
        code: 'bad_request',
        message: 'Android clipboard has no text to send.',
      );
    }
    await api.postClipboard(text);
  }

  Future<void> copyHostClipboardToDevice() async {
    final text = _transfers.latestClipboardText;
    if (text == null || text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> shareLinkToHost(String url, {String? title}) async {
    final api = _pairing.apiClient;
    if (api == null) {
      throw const DropLinkException(
        code: 'not_connected',
        message: 'Connect to a Windows PC first.',
      );
    }
    await api.postLink(url.trim(), title: title);
  }

  Future<void> updateClipboardImageSync(bool enabled) async {
    _settings = _settings.copyWith(clipboardImageSyncEnabled: enabled);
    await _settingsStore.save(_settings);
    notifyListeners();
  }

  Future<void> pushClipboardImageToHost() async {
    if (!_settings.clipboardSyncEnabled || !_settings.clipboardImageSyncEnabled) {
      throw const DropLinkException(
        code: 'forbidden',
        message: 'Enable Image Clipboard Sync in Settings first.',
      );
    }
    final api = _pairing.apiClient;
    if (api == null) {
      throw const DropLinkException(
        code: 'not_connected',
        message: 'Connect to a Windows PC first.',
      );
    }
    final res = await _ecosystemChannel.invokeMapMethod<String, dynamic>(
      'readClipboardImage',
      {'maxBytes': 10 * 1024 * 1024},
    );
    final b64 = res?['imageBase64'] as String?;
    final mime = res?['mimeType'] as String? ?? 'image/png';
    if (b64 == null || b64.isEmpty) {
      throw const DropLinkException(
        code: 'bad_request',
        message: 'Android clipboard has no image to send.',
      );
    }
    await api.postClipboardImage(b64, mimeType: mime);
  }

  Future<void> handleIncomingShare(SharedIntentPayload payload) async {
    if (!_pairing.state.isReadyForTransfer) {
      _pendingShare = payload;
      _setBannerNotice('Connect to your Windows PC to send the shared item.');
      return;
    }
    switch (payload.kind) {
      case SharedIntentKind.url:
        if (payload.text != null) {
          await shareLinkToHost(payload.text!, title: payload.subject);
          _setBannerNotice('Shared link sent to Windows.');
        }
        break;
      case SharedIntentKind.text:
        if (payload.text != null && _settings.clipboardSyncEnabled) {
          await _pairing.apiClient?.postClipboard(payload.text!);
          _setBannerNotice('Shared text sent to Windows clipboard.');
        } else {
          _setBannerNotice('Enable Clipboard Sync in Settings to share text.');
        }
        break;
      case SharedIntentKind.files:
        final sources = payload.files
            .map(
              (f) => UploadSourceFile(
                fileName: sanitizeFileName(f.fileName),
                fileSize: f.fileSize,
                uriString: f.uri,
                mimeType: f.mimeType ?? lookupMimeType(f.fileName),
              ),
            )
            .toList();
        if (sources.isNotEmpty) {
          await _transfers.enqueueUploads(sources);
          _setBannerNotice(
            'Sending ${sources.length} shared file${sources.length == 1 ? '' : 's'} to Windows.',
          );
        }
        break;
    }
  }

  Future<void> refreshSyncRules() async {
    final api = _pairing.apiClient;
    if (api == null) return;
    try {
      final json = await api.getSyncManifest();
      final list = json['rules'] as List<dynamic>? ?? const [];
      _syncRules = list
          .whereType<Map<String, dynamic>>()
          .map(FolderSyncRule.fromJson)
          .toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> addFolderSyncRule() async {
    final api = _pairing.apiClient;
    if (api == null) {
      throw const DropLinkException(
        code: 'not_connected',
        message: 'Connect to a Windows PC before adding a sync rule.',
      );
    }
    final dir = await _safStorage.pickDestinationFolder();
    if (dir == null) return;
    final json = await api.upsertSyncRule(
      remoteLabel: dir.displayName,
      remoteUri: dir.treeUri,
    );
    final list = json['rules'] as List<dynamic>? ?? const [];
    _syncRules = list
        .whereType<Map<String, dynamic>>()
        .map(FolderSyncRule.fromJson)
        .toList();
    notifyListeners();
  }

  Future<void> toggleSyncRule(String ruleId, bool paused) async {
    final api = _pairing.apiClient;
    if (api == null) return;
    final json = await api.toggleSyncRule(ruleId, paused);
    final list = json['rules'] as List<dynamic>? ?? const [];
    _syncRules = list
        .whereType<Map<String, dynamic>>()
        .map(FolderSyncRule.fromJson)
        .toList();
    notifyListeners();
  }

  Future<void> removeSyncRule(String ruleId) async {
    final api = _pairing.apiClient;
    if (api == null) return;
    final json = await api.deleteSyncRule(ruleId);
    final list = json['rules'] as List<dynamic>? ?? const [];
    _syncRules = list
        .whereType<Map<String, dynamic>>()
        .map(FolderSyncRule.fromJson)
        .toList();
    notifyListeners();
  }

  Future<int> runSyncRule(FolderSyncRule rule) async {
    final api = _pairing.apiClient;
    if (api == null || rule.paused || !rule.enabled) return 0;
    final treeUri = rule.remoteUri;
    if (treeUri == null || treeUri.isEmpty) {
      _setBannerNotice(
        'Pick a local Android folder for "${rule.remoteLabel}" first.',
      );
      return 0;
    }

    try {
      final manifestJson = await api.getSyncManifest(ruleId: rule.ruleId);
      final remoteFiles = (manifestJson['files'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SyncManifestEntry.fromJson)
          .toList();
      final remoteByPath = <String, int>{
        for (final f in remoteFiles) f.relativePath: f.fileSize,
      };

      final localFiles = await _safStorage.listTreeFiles(treeUri);
      final toUpload = <UploadSourceFile>[];
      for (final f in localFiles) {
        final rel = f['relativePath'] as String? ?? '';
        final size = (f['sizeBytes'] as num?)?.toInt() ?? 0;
        final uri = f['uri'] as String? ?? '';
        final name = f['fileName'] as String? ?? 'file';
        if (rel.isEmpty || uri.isEmpty) continue;
        if (remoteByPath[rel] == size) continue;
        toUpload.add(
          UploadSourceFile(
            fileName: sanitizeFileName(name),
            fileSize: size,
            uriString: uri,
            mimeType: f['mimeType'] as String? ?? lookupMimeType(name),
            relativePath: rel,
            ruleId: rule.ruleId,
          ),
        );
      }

      if (toUpload.isNotEmpty) {
        await _transfers.enqueueUploads(toUpload);
      }
      await api.completeSyncRule(rule.ruleId, filesSynced: toUpload.length);
      await refreshSyncRules();
      _setBannerNotice(
        'Synced ${toUpload.length} new/updated file${toUpload.length == 1 ? '' : 's'} for ${rule.remoteLabel}.',
      );
      return toUpload.length;
    } catch (e) {
      await api
          .completeSyncRule(rule.ruleId, filesSynced: 0, error: e.toString())
          .catchError((_) => <String, dynamic>{});
      _setBannerNotice('Sync failed for ${rule.remoteLabel}: $e');
      return 0;
    }
  }

  void _handleEcosystemWsEvent(DropLinkWsEvent evt) {
    if (evt.type == DropLinkEventType.syncRulesUpdated) {
      final list = evt.data['rules'] as List<dynamic>? ?? const [];
      _syncRules = list
          .whereType<Map<String, dynamic>>()
          .map(FolderSyncRule.fromJson)
          .toList();
      notifyListeners();
    } else if (evt.type == DropLinkEventType.syncTriggered) {
      final rule = FolderSyncRule.fromJson(evt.data);
      unawaited(runSyncRule(rule));
    } else if (evt.type == DropLinkEventType.clipboardUpdated &&
        evt.data['contentType'] == 'image' &&
        _settings.clipboardSyncEnabled &&
        _settings.clipboardImageSyncEnabled) {
      final b64 = evt.data['imageBase64'] as String?;
      final mime = evt.data['mimeType'] as String? ?? 'image/png';
      if (b64 != null && b64.isNotEmpty) {
        unawaited(
          _ecosystemChannel
              .invokeMethod<void>('writeClipboardImage', {
                'imageBase64': b64,
                'mimeType': mime,
                'maxBytes': 10 * 1024 * 1024,
              })
              .catchError((_) {}),
        );
        _setBannerNotice('Received image clipboard from Windows.');
      }
    }
  }

  void _setBannerNotice(String message) {
    _noticeMessage = message;
    notifyListeners();
  }

  void clearNotice() {
    _noticeMessage = null;
    notifyListeners();
  }

  void _onChildChanged() {
    notifyListeners();
  }

  @override
  void dispose() {
    _wsEcoSub?.cancel();
    _pairing.removeListener(_onChildChanged);
    _transfers.removeListener(_onChildChanged);
    _transfers.dispose();
    _pairing.dispose();
    super.dispose();
  }
}
