import 'dart:io';

import 'package:flutter/services.dart';

/// Binds Android sockets to the active Wi-Fi interface when talking to a local
/// Windows Hotspot host so Cellular Mobile Data does not intercept unvalidated
/// local-only Wi-Fi connections.
class WifiNetworkService {
  static const MethodChannel _channel =
      MethodChannel('com.droplink.droplink/network');

  Future<bool> bindWifiIfAvailable() async {
    if (!Platform.isAndroid) {
      return false;
    }
    try {
      final bound = await _channel.invokeMethod<bool>('bindWifiNetwork');
      return bound ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> connectToHotspot({
    required String ssid,
    String? passphrase,
  }) async {
    if (!Platform.isAndroid || ssid.trim().isEmpty) {
      return false;
    }
    try {
      final connected = await _channel.invokeMethod<bool>(
        'connectToHotspot',
        {
          'ssid': ssid.trim(),
          if (passphrase != null && passphrase.trim().isNotEmpty)
            'passphrase': passphrase.trim(),
        },
      );
      return connected ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openWifiSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openWifiSettings');
    } catch (_) {}
  }

  Future<void> unbind() async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('unbindNetwork');
    } catch (_) {
      // Ignore in headless/test environments
    }
  }
}
