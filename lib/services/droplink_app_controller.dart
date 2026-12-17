import 'dart:async';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mime/mime.dart';

import '../core/errors.dart';

import '../core/formatters.dart';
import '../core/lifecycle_state.dart';
import '../models/app_settings.dart';
import '../models/paired_credentials.dart';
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

  final SettingsStore _settingsStore;
  final SafStorageService _safStorage;
  late final PairingController _pairing;
  late final TransferController _transfers;

  AppSettings _settings = const AppSettings();
  bool _initialized = false;
  int? _availableStorageBytes;
  bool _safFolderValid = false;
  String? _noticeMessage;

  PairingController get pairing => _pairing;
  TransferController get transfers => _transfers;
  AppSettings get settings => _settings;
  bool get initialized => _initialized;
  int? get availableStorageBytes => _availableStorageBytes;
  bool get safFolderValid => _safFolderValid;
  String? get noticeMessage => _noticeMessage;

  Future<void> initialize() async {
    _settings = await _settingsStore.load();
    await _refreshSafFolderState();
    await _pairing.initialize(
      deviceName: _settings.deviceName,
      autoReconnect: _settings.autoReconnect,
    );
    if (_pairing.state.isReadyForTransfer) {
      await _transfers.syncFromServer();
    }
    _initialized = true;
    notifyListeners();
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
    _pairing.removeListener(_onChildChanged);
    _transfers.removeListener(_onChildChanged);
    _transfers.dispose();
    _pairing.dispose();
    super.dispose();
  }
}
