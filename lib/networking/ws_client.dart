import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/constants.dart';
import '../models/ws_event.dart';
import 'tls_pinning.dart';

typedef WebSocketConnector = Future<WebSocket> Function(
  String url, {
  Map<String, dynamic>? headers,
  HttpClient? customClient,
});

/// Certificate-pinned WebSocket listener for `/api/v1/events`.
class DropLinkWsClient {
  DropLinkWsClient({
    WebSocketConnector? connector,
  }) : _connector = connector ?? WebSocket.connect;

  final WebSocketConnector _connector;

  final _eventsController = StreamController<DropLinkWsEvent>.broadcast();
  final _connectionLostController = StreamController<String>.broadcast();

  Stream<DropLinkWsEvent> get events => _eventsController.stream;
  Stream<String> get onDisconnected => _connectionLostController.stream;

  WebSocket? _socket;
  HttpClient? _pinnedClient;
  StreamSubscription<dynamic>? _subscription;
  bool _intentionallyClosed = false;

  bool get isConnected =>
      _socket != null && _socket!.readyState == WebSocket.open;

  Future<void> connect({
    required String host,
    required int port,
    required String fingerprint,
    required String authToken,
  }) async {
    await disconnect();
    _intentionallyClosed = false;

    final client = createPinnedHttpClient(
      expectedFingerprintHex: fingerprint,
      connectionTimeout: DropLinkConstants.apiTimeout,
    );
    _pinnedClient = client;

    final wsUri = Uri(
      scheme: 'wss',
      host: host,
      port: port,
      path: '/api/v1/events',
      queryParameters: {'token': authToken},
    );

    try {
      final socket = await _connector(
        wsUri.toString(),
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer $authToken',
        },
        customClient: client,
      ).timeout(DropLinkConstants.apiTimeout);

      _socket = socket;
      socket.pingInterval = const Duration(seconds: 15);

      _subscription = socket.listen(
        _handleMessage,
        onError: (Object err) {
          if (!_intentionallyClosed) {
            _connectionLostController.add(err.toString());
          }
        },
        onDone: () {
          if (!_intentionallyClosed) {
            _connectionLostController.add('WebSocket closed by host');
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      client.close(force: true);
      _pinnedClient = null;
      rethrow;
    }
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final event = DropLinkWsEvent.fromJson(decoded);
        _eventsController.add(event);
      }
    } catch (_) {
      // Ignore malformed frames cleanly
    }
  }

  Future<void> disconnect() async {
    _intentionallyClosed = true;
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _socket?.close();
    } catch (_) {
    }
    _socket = null;
    _pinnedClient?.close(force: true);
    _pinnedClient = null;
  }

  Future<void> dispose() async {
    await disconnect();
    await _eventsController.close();
    await _connectionLostController.close();
  }
}
