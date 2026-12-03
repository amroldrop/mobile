import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../models/paired_credentials.dart';

abstract interface class SecureKeyValueAdapter {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValueAdapter implements SecureKeyValueAdapter {
  FlutterSecureKeyValueAdapter({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Android Keystore-backed credential store for paired Windows hosts and device ID.
class SecureCredentialStore {
  SecureCredentialStore({SecureKeyValueAdapter? adapter})
      : _adapter = adapter ?? FlutterSecureKeyValueAdapter();

  static const _deviceIdKey = 'droplink_device_id';
  static const _trustedLaptopsKey = 'droplink_trusted_laptops_v1';
  static const _activeLaptopKey = 'droplink_active_laptop_key';

  final SecureKeyValueAdapter _adapter;
  final Uuid _uuid = const Uuid();

  Future<String> getOrCreateDeviceId() async {
    final existing = await _adapter.read(_deviceIdKey);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing.trim();
    }
    final generated = _uuid.v4();
    await _adapter.write(_deviceIdKey, generated);
    return generated;
  }

  Future<List<PairedCredentials>> loadTrustedLaptops() async {
    final raw = await _adapter.read(_trustedLaptopsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(PairedCredentials.fromJson)
          .where((c) => c.hasValidBaseFields)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<PairedCredentials?> loadActiveCredentials() async {
    final all = await loadTrustedLaptops();
    if (all.isEmpty) return null;
    final activeKey = await _adapter.read(_activeLaptopKey);
    if (activeKey != null) {
      for (final item in all) {
        if (item.idKey == activeKey) {
          return item;
        }
      }
    }
    return all.first;
  }

  Future<void> saveCredentials(
    PairedCredentials credentials, {
    bool setAsActive = true,
  }) async {
    final existing = await loadTrustedLaptops();
    final updated = <PairedCredentials>[
      credentials,
      ...existing.where((c) => c.idKey != credentials.idKey),
    ];
    await _adapter.write(
      _trustedLaptopsKey,
      jsonEncode(updated.map((e) => e.toJson()).toList()),
    );
    if (setAsActive) {
      await _adapter.write(_activeLaptopKey, credentials.idKey);
    }
  }

  Future<void> setActiveLaptop(String idKey) async {
    await _adapter.write(_activeLaptopKey, idKey);
  }

  Future<void> removeLaptop(String idKey) async {
    final existing = await loadTrustedLaptops();
    final remaining = existing.where((c) => c.idKey != idKey).toList();
    if (remaining.isEmpty) {
      await _adapter.delete(_trustedLaptopsKey);
      await _adapter.delete(_activeLaptopKey);
      return;
    }
    await _adapter.write(
      _trustedLaptopsKey,
      jsonEncode(remaining.map((e) => e.toJson()).toList()),
    );
    final activeKey = await _adapter.read(_activeLaptopKey);
    if (activeKey == idKey) {
      await _adapter.write(_activeLaptopKey, remaining.first.idKey);
    }
  }

  Future<void> clearAll() async {
    await _adapter.delete(_trustedLaptopsKey);
    await _adapter.delete(_activeLaptopKey);
  }
}
