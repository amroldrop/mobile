import 'package:flutter/material.dart';

/// User preferences persisted locally via SharedPreferences.
class AppSettings {
  const AppSettings({
    this.deviceName = 'Android Phone',
    this.themeMode = ThemeMode.system,
    this.autoReconnect = true,
    this.safTreeUri,
    this.safFolderName,
  });

  final String deviceName;
  final ThemeMode themeMode;
  final bool autoReconnect;
  final String? safTreeUri;
  final String? safFolderName;

  bool get hasReceiveFolder =>
      safTreeUri != null && safTreeUri!.isNotEmpty;

  AppSettings copyWith({
    String? deviceName,
    ThemeMode? themeMode,
    bool? autoReconnect,
    String? safTreeUri,
    String? safFolderName,
    bool clearSafFolder = false,
  }) {
    return AppSettings(
      deviceName: deviceName ?? this.deviceName,
      themeMode: themeMode ?? this.themeMode,
      autoReconnect: autoReconnect ?? this.autoReconnect,
      safTreeUri: clearSafFolder ? null : (safTreeUri ?? this.safTreeUri),
      safFolderName:
          clearSafFolder ? null : (safFolderName ?? this.safFolderName),
    );
  }
}
