// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';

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

  /// The name the user gave this device, or empty before they have. There is
  /// no default: a made-up name ("iPhone", a host name) does not tell the
  /// household's devices apart, so the setup screen asks for one instead.
  Future<String> getDeviceName() async {
    return (await database.getSetting(deviceNameKey))?.trim() ?? '';
  }

  Future<void> setDeviceName(String name) async {
    await database.setSetting(key: deviceNameKey, value: name.trim());
  }
}
