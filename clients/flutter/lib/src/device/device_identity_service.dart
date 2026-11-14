// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:io';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import 'browser.dart';

/// Persists a stable per-installation device identifier for sync.
class DeviceIdentityService {
  DeviceIdentityService({required this.database, Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  static const String _deviceIdKey = 'device.id';
  static const String deviceNameKey = 'device.name';

  final LocalDatabase database;
  final Uuid _uuid;

  Future<String> getOrCreateDeviceId() async {
    final existing = await database.getSetting(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    final created = _uuid.v4();
    await database.setSetting(key: _deviceIdKey, value: created);
    return created;
  }

  Future<String> getOrCreateDeviceName() async {
    final existing = await database.getSetting(deviceNameKey);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing.trim();
    }

    final created = _defaultDeviceName();
    await database.setSetting(key: deviceNameKey, value: created);
    return created;
  }

  Future<void> setDeviceName(String name) async {
    final trimmed = name.trim();
    await database.setSetting(
      key: deviceNameKey,
      value: trimmed.isEmpty ? _defaultDeviceName() : trimmed,
    );
  }

  String _defaultDeviceName() {
    final fromBrowser = browserDeviceName();
    if (fromBrowser != null) return fromBrowser;
    try {
      if (Platform.localHostname.trim().isNotEmpty) {
        return Platform.localHostname.trim();
      }
    } catch (_) {
      // Hostname is display-only metadata.
    }
    return 'This device';
  }
}
