// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../local/local_database.dart';

class SecureSettingsService {
  SecureSettingsService({
    FlutterSecureStorage? storage,
    LocalDatabase? database,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _database = database ?? LocalDatabase.instance;

  final FlutterSecureStorage _storage;
  final LocalDatabase _database;
  static const String _tmdbApiKeyStorageKey = 'mytv.tmdb.apiKey';

  /// Set while the device has no key because its user removed it, so the
  /// server's is not copied again (`TmdbKeyProvisioningService`). Clear
  /// Device Data empties the settings after the key, and this with them.
  static const String _tmdbApiKeyRemovedKey = 'tmdb.apiKeyRemoved';

  bool get _useSecureStorage {
    if (kIsWeb) {
      return false;
    }

    return !Platform.isLinux;
  }

  Future<String?> readTmdbApiKey() async {
    if (!_useSecureStorage) {
      final value = await _database.getSetting('tmdb.apiKey');
      if (value == null) {
        return null;
      }

      final trimmed = value.trim();
      if (trimmed.isEmpty) {
        return null;
      }

      return trimmed;
    }

    final value = await _storage.read(key: _tmdbApiKeyStorageKey);
    if (value == null) {
      return null;
    }

    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    return trimmed;
  }

  Future<void> writeTmdbApiKey(String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await clearTmdbApiKey();
      return;
    }

    await _database.setSetting(key: _tmdbApiKeyRemovedKey, value: '');
    if (!_useSecureStorage) {
      await _database.setSetting(key: 'tmdb.apiKey', value: trimmed);
      return;
    }

    await _storage.write(key: _tmdbApiKeyStorageKey, value: trimmed);
  }

  Future<bool> tmdbApiKeyWasRemoved() async =>
      await _database.getSetting(_tmdbApiKeyRemovedKey) == '1';

  Future<void> clearTmdbApiKey() async {
    // Saving the device settings with no key set clears it too, which
    // removes nothing.
    if (await readTmdbApiKey() == null) return;
    await _database.setSetting(key: _tmdbApiKeyRemovedKey, value: '1');
    if (!_useSecureStorage) {
      await _database.setSetting(key: 'tmdb.apiKey', value: '');
      return;
    }

    await _storage.delete(key: _tmdbApiKeyStorageKey);
  }

  Future<void> migrateLegacyTmdbApiKeyFromDatabase(
    LocalDatabase database,
  ) async {
    if (!_useSecureStorage) {
      return;
    }

    final secureValue = await readTmdbApiKey();
    if (secureValue != null) {
      return;
    }

    final legacyValue = (await database.getSetting('tmdb.apiKey'))?.trim();
    if (legacyValue == null || legacyValue.isEmpty) {
      return;
    }

    await writeTmdbApiKey(legacyValue);
    await database.setSetting(key: 'tmdb.apiKey', value: '');
  }
}
