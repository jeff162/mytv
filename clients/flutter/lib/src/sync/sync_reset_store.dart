// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_database.dart';
import '../server/server_connection_service.dart';
import 'sync_types.dart';

/// What this device remembers about server resets, per server and profile:
/// the sync generations it last synced against (see `SyncGenerations`),
/// and whether its user chose to keep this device's copy of the profile
/// apart from the server after a reset.
class SyncResetStore {
  const SyncResetStore(this.database);

  final LocalDatabase database;

  Future<String> _scope(String profileId) async {
    final instanceId =
        await database.getSetting(
          ServerConnectionService.serverInstanceIdKey,
        ) ??
        'local';
    return '$instanceId.$profileId';
  }

  Future<int?> _readInt(String key) async =>
      int.tryParse(await database.getSetting(key) ?? '');

  Future<void> _writeInt(String key, int? value) => value == null
      ? database.deleteSetting(key)
      : database.setSetting(key: key, value: '$value');

  /// The profile generation this device last synced against, or null before
  /// its first sync with this server.
  Future<int?> profileGeneration(String profileId) async =>
      _readInt(await profileGenerationKey(profileId));

  /// The household sources generation this device last synced against, or
  /// null while it does not share the household list.
  Future<int?> householdSourcesGeneration(String profileId) async =>
      _readInt(await householdSourcesGenerationKey(profileId));

  Future<void> setProfileGeneration(String profileId, int? value) async =>
      _writeInt(await profileGenerationKey(profileId), value);

  Future<void> setHouseholdSourcesGeneration(
    String profileId,
    int? value,
  ) async => _writeInt(await householdSourcesGenerationKey(profileId), value);

  /// The settings the generations are kept under, for writing them in the
  /// same transaction as the data they describe.
  Future<String> profileGenerationKey(String profileId) async =>
      'sync.generation.profile.${await _scope(profileId)}';

  Future<String> householdSourcesGenerationKey(String profileId) async =>
      'sync.generation.householdSources.${await _scope(profileId)}';

  /// The run of this server (`ServerStart`) this device last synced
  /// during, kept per server rather than per profile, or null before its
  /// first sync with a server that records runs.
  Future<ServerStart?> serverStart() async {
    final raw = await database.getSetting(await _serverStartKey());
    final separator = raw?.indexOf(':') ?? -1;
    if (raw == null || separator <= 0) return null;
    final number = int.tryParse(raw.substring(0, separator));
    final id = raw.substring(separator + 1);
    if (number == null || id.isEmpty) return null;
    return ServerStart(number: number, id: id);
  }

  Future<void> setServerStart(ServerStart start) async => database.setSetting(
    key: await _serverStartKey(),
    value: '${start.number}:${start.id}',
  );

  Future<String> _serverStartKey() async =>
      'sync.serverStart.${await database.getSetting(ServerConnectionService.serverInstanceIdKey) ?? 'local'}';

  /// Makes the next sync of [profileId] with this server ask, as after a
  /// reset, whether to reload it or keep this device's copy: used when this
  /// device's copy was synced with a different server. Server generations
  /// start at 0 and only go up, so -1 never matches.
  Future<void> markResetPending(String profileId) =>
      setProfileGeneration(profileId, -1);

  /// Whether the user chose to keep this device's copy of the profile after
  /// a reset, so it no longer syncs with this server until they reload it.
  Future<bool> isKeptOnDevice(String profileId) async =>
      await database.getSetting(
        'sync.keptOnDevice.${await _scope(profileId)}',
      ) ==
      'true';

  Future<void> setKeptOnDevice(String profileId, bool kept) async {
    final key = 'sync.keptOnDevice.${await _scope(profileId)}';
    if (kept) {
      await database.setSetting(key: key, value: 'true');
    } else {
      await database.deleteSetting(key);
    }
  }
}
