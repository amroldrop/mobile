import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';

class SettingsStore {
  static const _deviceNameKey = 'droplink_device_name';
  static const _themeModeKey = 'droplink_theme_mode';
  static const _autoReconnectKey = 'droplink_auto_reconnect';
  static const _clipboardSyncKey = 'droplink_clipboard_sync';
  static const _clipboardImageSyncKey = 'droplink_clipboard_image_sync';
  static const _safTreeUriKey = 'droplink_saf_tree_uri';
  static const _safFolderNameKey = 'droplink_saf_folder_name';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final themeRaw = prefs.getString(_themeModeKey);
    final themeMode = switch (themeRaw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return AppSettings(
      deviceName: prefs.getString(_deviceNameKey) ?? 'Android Phone',
      themeMode: themeMode,
      autoReconnect: prefs.getBool(_autoReconnectKey) ?? true,
      clipboardSyncEnabled: prefs.getBool(_clipboardSyncKey) ?? false,
      clipboardImageSyncEnabled: prefs.getBool(_clipboardImageSyncKey) ?? false,
      safTreeUri: prefs.getString(_safTreeUriKey),
      safFolderName: prefs.getString(_safFolderNameKey),
    );
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deviceNameKey, settings.deviceName);
    await prefs.setString(_themeModeKey, settings.themeMode.name);
    await prefs.setBool(_autoReconnectKey, settings.autoReconnect);
    await prefs.setBool(_clipboardSyncKey, settings.clipboardSyncEnabled);
    await prefs.setBool(
        _clipboardImageSyncKey, settings.clipboardImageSyncEnabled);
    if (settings.safTreeUri != null && settings.safTreeUri!.isNotEmpty) {
      await prefs.setString(_safTreeUriKey, settings.safTreeUri!);
    } else {
      await prefs.remove(_safTreeUriKey);
    }
    if (settings.safFolderName != null && settings.safFolderName!.isNotEmpty) {
      await prefs.setString(_safFolderNameKey, settings.safFolderName!);
    } else {
      await prefs.remove(_safFolderNameKey);
    }
  }
}
