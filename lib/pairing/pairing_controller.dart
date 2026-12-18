import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/constants.dart';
import '../core/errors.dart';
import '../core/lifecycle_state.dart';
import '../models/paired_credentials.dart';
import '../models/qr_payload.dart';
import '../models/ws_event.dart';
import '../networking/droplink_api_client.dart';
import '../networking/wifi_network_service.dart';
import '../networking/ws_client.dart';
import '../storage/secure_credential_store.dart';

typedef ApiClientFactory = DropLinkApiClient Function({
  required String host,
  required int port,
  required String fingerprint,
  String? authToken,
});

/// Manages pairing, credential persistence, reconnection, and WS lifecycle.
class PairingController extends ChangeNotifier {
  PairingController({
    required this._credentialStore,
    DropLinkWsClient? wsClient,
    ApiClientFactory? apiClientFactory,
    WifiNetworkService? wifiNetworkService,
  })  : _wsClient = wsClient ?? DropLinkWsClient(),
        _apiClientFactory = apiClientFactory ?? _defaultApiClientFactory,
        _wifiNetworkService = wifiNetworkService ?? WifiNetworkService();

  static DropLinkApiClient _defaultApiClientFactory({
    required String host,
    required int port,
    required String fingerprint,
    String? authToken,
  }) {
    return DropLinkApiClient(
      host: host,
      port: port,
      fingerprint: fingerprint,
      authToken: authToken,
    );
  }

  final SecureCredentialStore _credentialStore;
  final DropLinkWsClient _wsClient;
  final ApiClientFactory _apiClientFactory;
  final WifiNetworkService _wifiNetworkService;

  ConnectionLifecycleState _state = ConnectionLifecycleState.disconnected;
  PairedCredentials? _activeCredentials;
  List<PairedCredentials> _trustedLaptops = const [];
  DropLinkApiClient? _apiClient;
  String? _errorMessage;
  String? _pendingHotspotSsid;
  String? _pendingHotspotPassphrase;
  String? _deviceId;
  bool _hasActiveTransfer = false;

  StreamSubscription<DropLinkWsEvent>? _wsSub;
  StreamSubscription<String>? _wsDisconnectSub;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;

  ConnectionLifecycleState get state => _state;
  PairedCredentials? get activeCredentials => _activeCredentials;
  List<PairedCredentials> get trustedLaptops => _trustedLaptops;
  DropLinkApiClient? get apiClient => _apiClient;
  String? get errorMessage => _errorMessage;
  String? get pendingHotspotSsid => _pendingHotspotSsid;
  String? get pendingHotspotPassphrase => _pendingHotspotPassphrase;
  String? get deviceId => _deviceId;
  Stream<DropLinkWsEvent> get events => _wsClient.events;

  Future<void> initialize({
    required String deviceName,
    bool autoReconnect = true,
  }) async {
    _deviceId = await _credentialStore.getOrCreateDeviceId();
    _trustedLaptops = await _credentialStore.loadTrustedLaptops();
    _activeCredentials = await _credentialStore.loadActiveCredentials();
    _subscribeWsStreams();
    notifyListeners();

    if (_activeCredentials != null && autoReconnect) {
      await reconnectStored(deviceName: deviceName);
    }
  }

  void _subscribeWsStreams() {
    _wsSub?.cancel();
    _wsDisconnectSub?.cancel();
    _wsSub = _wsClient.events.listen(_handleWsEvent);
    _wsDisconnectSub = _wsClient.onDisconnected.listen((reason) {
      if (_state == ConnectionLifecycleState.disconnected ||
          _state == ConnectionLifecycleState.sessionExpired) {
        return;
      }
      _errorMessage = reason;
      _setState(ConnectionLifecycleState.connectionLost);
    });
  }

  Future<void> pairFromQrJson(
    String rawQrJson, {
    required String deviceName,
  }) async {
    _reconnectTimer?.cancel();
    _errorMessage = null;
    final payload = QrPairingPayload.parse(rawQrJson);
    _pendingHotspotSsid = payload.ssid;
    _pendingHotspotPassphrase = payload.passphrase;
    final devId = _deviceId ?? await _credentialStore.getOrCreateDeviceId();
    _deviceId = devId;

    _setState(ConnectionLifecycleState.pairing);
    if (payload.ssid != null && payload.ssid!.isNotEmpty) {
      final joined = await _wifiNetworkService.connectToHotspot(
        ssid: payload.ssid!,
        passphrase: payload.passphrase,
      );
      if (!joined) {
        await _wifiNetworkService.bindWifiIfAvailable();
      }
    } else {
      await _wifiNetworkService.bindWifiIfAvailable();
    }
    final client = _apiClientFactory(
      host: payload.host,
      port: payload.port,
      fingerprint: payload.fingerprint,
    );

    try {
      final response = await client.pair(
        sessionId: payload.sessionId,
        token: payload.token,
        deviceId: devId,
        deviceName: deviceName,
      );

      final creds = PairedCredentials(
        deviceId: response.deviceId.isNotEmpty ? response.deviceId : devId,
        authToken: response.authToken,
        reconnectSecret: response.reconnectSecret,
        laptopName: response.laptopName.isNotEmpty
            ? response.laptopName
            : payload.deviceName,
        host: payload.host,
        port: payload.port,
        fingerprint: payload.fingerprint,
        sessionId: response.sessionId,
        expiresAt: response.expiresAt,
        pairedAt: DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000,
      );

      await _credentialStore.saveCredentials(creds, setAsActive: true);
      _trustedLaptops = await _credentialStore.loadTrustedLaptops();
      _activeCredentials = creds;

      _apiClient?.close();
      _apiClient = client;

      await _connectWebSocket(creds);
      _reconnectAttempt = 0;
      _pendingHotspotSsid = null;
      _pendingHotspotPassphrase = null;
      _setState(ConnectionLifecycleState.connected);
    } catch (e) {
      client.close();
      _errorMessage = _formatError(e);
      _setState(ConnectionLifecycleState.disconnected);
      rethrow;
    }
  }

  Future<bool> reconnectStored({
    required String deviceName,
    String? overrideHost,
    int? overridePort,
    PairedCredentials? target,
  }) async {
    _reconnectTimer?.cancel();
    final baseCreds = target ?? _activeCredentials;
    if (baseCreds == null) {
      _setState(ConnectionLifecycleState.disconnected);
      return false;
    }

    final host = (overrideHost != null && overrideHost.trim().isNotEmpty)
        ? overrideHost.trim()
        : baseCreds.host;
    final port = overridePort ?? baseCreds.port;

    _errorMessage = null;
    _setState(ConnectionLifecycleState.reconnecting);
    await _wifiNetworkService.bindWifiIfAvailable();

    final client = _apiClientFactory(
      host: host,
      port: port,
      fingerprint: baseCreds.fingerprint,
    );

    try {
      final response = await client.reconnect(
        deviceId: baseCreds.deviceId,
        reconnectSecret: baseCreds.reconnectSecret,
        deviceName: deviceName,
      );

      final updated = baseCreds.copyWith(
        host: host,
        port: port,
        authToken: response.authToken,
        reconnectSecret: response.reconnectSecret.isNotEmpty
            ? response.reconnectSecret
            : baseCreds.reconnectSecret,
        laptopName: response.laptopName.isNotEmpty
            ? response.laptopName
            : baseCreds.laptopName,
        sessionId: response.sessionId,
        expiresAt: response.expiresAt,
      );

      await _credentialStore.saveCredentials(updated, setAsActive: true);
      _trustedLaptops = await _credentialStore.loadTrustedLaptops();
      _activeCredentials = updated;

      _apiClient?.close();
      _apiClient = client;

      await _connectWebSocket(updated);
      _reconnectAttempt = 0;
      _setState(ConnectionLifecycleState.connected);
      return true;
    } on DropLinkException catch (e) {
      client.close();
      _errorMessage = e.message;
      if (e.isAuthFailure) {
        _setState(ConnectionLifecycleState.sessionExpired);
      } else {
        _setState(ConnectionLifecycleState.connectionLost);
      }
      return false;
    } catch (e) {
      client.close();
      _errorMessage = _formatError(e);
      _setState(ConnectionLifecycleState.connectionLost);
      return false;
    }
  }

  Future<void> _connectWebSocket(PairedCredentials creds) async {
    await _wsClient.connect(
      host: creds.host,
      port: creds.port,
      fingerprint: creds.fingerprint,
      authToken: creds.authToken,
    );
  }

  void _handleWsEvent(DropLinkWsEvent event) {
    switch (event.type) {
      case DropLinkEventType.deviceConnected:
        _errorMessage = null;
        _setState(
          _hasActiveTransfer
              ? ConnectionLifecycleState.transferring
              : ConnectionLifecycleState.connected,
        );
      case DropLinkEventType.deviceDisconnected:
        final reason = event.data['reason'] as String? ?? 'Disconnected by host';
        _errorMessage = reason;
        if (reason.toLowerCase().contains('revok') ||
            reason.toLowerCase().contains('expir')) {
          _setState(ConnectionLifecycleState.sessionExpired);
        } else {
          _setState(ConnectionLifecycleState.connectionLost);
        }
      case DropLinkEventType.transferStarted:
      case DropLinkEventType.transferProgress:
      case DropLinkEventType.transferResumed:
        _setState(ConnectionLifecycleState.transferring);
      case DropLinkEventType.transferPaused:
      case DropLinkEventType.transferCompleted:
      case DropLinkEventType.transferFailed:
      case DropLinkEventType.transferCancelled:
        if (_state == ConnectionLifecycleState.transferring && !_hasActiveTransfer) {
          _setState(ConnectionLifecycleState.connected);
        }
      case DropLinkEventType.clipboardUpdated:
      case DropLinkEventType.linkShared:
      case DropLinkEventType.syncRulesUpdated:
      case DropLinkEventType.syncTriggered:
      case DropLinkEventType.unknown:
        break;
    }
  }

  void setTransferring(bool transferring) {
    _hasActiveTransfer = transferring;
    if (transferring && _state == ConnectionLifecycleState.connected) {
      _setState(ConnectionLifecycleState.transferring);
    } else if (!transferring && _state == ConnectionLifecycleState.transferring) {
      _setState(ConnectionLifecycleState.connected);
    }
  }

  void scheduleReconnect(String deviceName) {
    if (_activeCredentials == null ||
        _state == ConnectionLifecycleState.sessionExpired ||
        _state == ConnectionLifecycleState.pairing) {
      return;
    }
    _reconnectTimer?.cancel();
    final exponent = _reconnectAttempt.clamp(0, 4);
    final delaySec = (DropLinkConstants.wsReconnectBaseDelay.inSeconds * (1 << exponent))
        .clamp(
      DropLinkConstants.wsReconnectBaseDelay.inSeconds,
      DropLinkConstants.wsReconnectMaxDelay.inSeconds,
    );
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      reconnectStored(deviceName: deviceName);
    });
  }

  Future<void> disconnect() async {
    _reconnectTimer?.cancel();
    await _wsClient.disconnect();
    await _wifiNetworkService.unbind();
    _apiClient?.close();
    _apiClient = null;
    _hasActiveTransfer = false;
    _errorMessage = null;
    _setState(ConnectionLifecycleState.disconnected);
  }

  Future<void> revokeLaptop(PairedCredentials creds) async {
    final isCurrent = _activeCredentials?.idKey == creds.idKey;
    if (isCurrent && _apiClient != null) {
      try {
        await _apiClient!.revokeDevice(creds.deviceId);
      } catch (_) {
        // Best effort if host is unreachable
      }
    }
    await _credentialStore.removeLaptop(creds.idKey);
    _trustedLaptops = await _credentialStore.loadTrustedLaptops();
    _activeCredentials = await _credentialStore.loadActiveCredentials();
    if (isCurrent) {
      await disconnect();
    } else {
      notifyListeners();
    }
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void _setState(ConnectionLifecycleState next) {
    if (_state != next) {
      _state = next;
    }
    notifyListeners();
  }

  String _formatError(Object error) {
    if (error is DropLinkException) return error.message;
    return error.toString();
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _wsSub?.cancel();
    _wsDisconnectSub?.cancel();
    _wsClient.dispose();
    _apiClient?.close();
    super.dispose();
  }
}
