import 'package:uuid/uuid.dart';

import '../local/local_database.dart';

/// Persists a stable per-installation device identifier for sync.
class DeviceIdentityService {
  DeviceIdentityService({
    required this.database,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  static const String _deviceIdKey = 'device.id';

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
}