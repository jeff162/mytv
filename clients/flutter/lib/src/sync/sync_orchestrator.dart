// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/auth_service.dart';
import '../local/local_database.dart';
import '../server/server_connection_service.dart';
import '../session/profile_share_secret_store.dart';
import '../session/session_bootstrap.dart';
import '../session/session_models.dart';
import '../home/home_snapshot_service.dart';
import 'local_sync_service.dart';
import 'sync_client.dart';
import 'sync_reset_store.dart';
import 'sync_types.dart';

class SyncOrchestrator {
  SyncOrchestrator({
    required this.database,
    required this.authService,
    required this.deviceIdProvider,
    required this.profileIdProvider,
    this.onProfileRemovedFromServer,
    this.onResetPending,
    ServerConnectionService? serverConnectionService,
    this._httpClient,
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(database: database);

  final LocalDatabase database;
  final AuthService authService;
  final Future<String> Function() deviceIdProvider;
  final Future<String?> Function() profileIdProvider;
  final ServerConnectionService serverConnectionService;

  /// For tests; each sync client otherwise makes its own.
  final http.Client? _httpClient;

  /// Called when the server turns out not to have the active profile, after
  /// it has been made device-only again (see [_keepOnDeviceOnly]).
  final void Function(AppProfile profile)? onProfileRemovedFromServer;

  /// Called when a sync stopped because the server's data was reset, or
  /// because this device was away too long, and the user has to choose
  /// between this device's copy and the server's.
  final void Function(PendingSyncReset reset)? onResetPending;

  SyncResetStore get _resetStore => SyncResetStore(database);

  static const _nothingSeeded = ProfileSnapshotSeedResult(
    shows: 0,
    sources: 0,
    recommendations: 0,
    contacts: 0,
  );

  Future<void> synchronizeNow() async {
    await bootstrapActiveProfileFromServer();
  }

  Future<ProfileSnapshotSeedResult> bootstrapActiveProfileFromServer() async {
    final activeProfileId = await _activeProfileId();
    if (!await _syncsWithServer(activeProfileId)) return _nothingSeeded;
    try {
      return await _synchronize(activeProfileId);
    } on SyncClientException catch (error) {
      if (!error.profileNotFound) rethrow;
      await _keepOnDeviceOnly(activeProfileId);
      return _nothingSeeded;
    } on SyncResetPending catch (reset) {
      await _reportReset(activeProfileId, reset.kind);
      return _nothingSeeded;
    }
  }

  /// Pushes queued changes, pulls the server's, and refreshes from the
  /// server's snapshot. First it compares the sync generations this device
  /// last synced against with the server's: a difference means the server's
  /// data was restored or wiped since (see [SyncGenerations]), and the user
  /// chooses what happens before anything is sent or applied.
  Future<ProfileSnapshotSeedResult> _synchronize(String profileId) async {
    final syncClient = await _buildSyncClient();
    final shared = await _sharesHouseholdSources();
    final server = await syncClient.fetchGenerations();
    final known = await _resetStore.profileGeneration(profileId);
    if (known != null && known != server.profile) {
      throw const SyncResetPending(SyncResetKind.profileRestored);
    }
    final knownSources = await _resetStore.householdSourcesGeneration(
      profileId,
    );
    // A household sources reset holds back only the sources: shows,
    // recommendations and friends keep syncing while the user decides.
    final sourcesReset =
        shared &&
        knownSources != null &&
        knownSources != server.householdSources;
    final syncSources = await _shouldSyncSources() && !sourcesReset;

    // The generations read above are the ones sent, and stored afterwards,
    // so a reset that lands during this sync shows up as a difference on
    // the next one.
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      syncSources: syncSources,
      profileGeneration: server.profile,
      householdSourcesGeneration: shared && syncSources
          ? server.householdSources
          : null,
    );
    await syncService.pushQueuedOperations();
    final cursorKey = await _cursorKey(profileId);
    final lastCursor = await database.getSetting(cursorKey);
    final cursorInt = int.tryParse(lastCursor ?? '0') ?? 0;
    final pullResult = await syncService.pullAndApply(since: cursorInt);
    final seedResult = await syncService.seedFromServerSnapshot(
      authoritative: pullResult.snapshotRequired || pullResult.deviceInactive,
    );
    await database.setSetting(
      key: cursorKey,
      value: pullResult.cursor.toString(),
    );
    await syncService.acknowledgePulledCursor(cursor: pullResult.cursor);
    await _resetStore.setProfileGeneration(profileId, server.profile);
    if (!sourcesReset) {
      await _resetStore.setHouseholdSourcesGeneration(
        profileId,
        shared ? server.householdSources : null,
      );
    }
    await _fetchShareSecretIfMissing(profileId);
    if (sourcesReset) {
      throw const SyncResetPending(SyncResetKind.householdSourcesRestored);
    }
    return seedResult;
  }

  Future<void> _reportReset(String profileId, SyncResetKind kind) async {
    final unsynced = await database.countQueuedOperations(
      profileId: profileId,
      entityTypes: kind == SyncResetKind.householdSourcesRestored
          ? LocalSyncService.sourceEntityTypes
          : null,
    );
    onResetPending?.call(
      PendingSyncReset(
        profileId: profileId,
        kind: kind,
        unsyncedChanges: unsynced,
      ),
    );
  }

  /// The user chose the server's copy of the active profile after a reset,
  /// or after keeping this device's copy apart: this device's queued
  /// changes are dropped and its copy is replaced with the server's,
  /// household sources included.
  Future<void> reloadProfileFromServer() async {
    final profileId = await _activeProfileId();
    final syncClient = await _buildSyncClient();
    final shared = await _sharesHouseholdSources();
    final server = await syncClient.fetchGenerations();
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      syncSources: await _shouldSyncSources(),
    );
    await syncService.discardQueuedOperations(
      kind: 'reloadedFromServer',
      reason: 'replaced by the server copy after a reset',
    );
    final cursorKey = await _cursorKey(profileId);
    final cursorInt =
        int.tryParse(await database.getSetting(cursorKey) ?? '0') ?? 0;
    final pullResult = await syncService.pullAndApply(since: cursorInt);
    await syncService.seedFromServerSnapshot(authoritative: true);
    await database.setSetting(
      key: cursorKey,
      value: pullResult.cursor.toString(),
    );
    await syncService.acknowledgePulledCursor(cursor: pullResult.cursor);
    await _resetStore.setProfileGeneration(profileId, server.profile);
    await _resetStore.setHouseholdSourcesGeneration(
      profileId,
      shared ? server.householdSources : null,
    );
    await _resetStore.setKeptOnDevice(profileId, false);
  }

  /// Replace for the active profile on the server: syncs first, so changes
  /// to what the backup does not replace are not lost, then has the server
  /// replace the profile's data with [backup] and reloads this device's
  /// copy from it without asking, because this device chose the reset.
  /// The server's Replace can also restore the profile's share secret, so
  /// it is fetched again. Returns false, having changed nothing, when a
  /// reset was already waiting; the user is asked about that one first.
  Future<bool> replaceProfileOnServer(Map<String, Object?> backup) {
    return _resetProfileOnServer((syncClient, profileId) async {
      await syncClient.importBackup(backup: backup, strategy: 'replace');
      await reloadProfileFromServer();
      await ProfileShareSecretStore(
        database,
      ).save(profileId, await syncClient.getShareSecret(profileId: profileId));
    });
  }

  /// Delete All My Data for the active profile on the server, in the same
  /// steps as [replaceProfileOnServer]: sync first, so changes to what the
  /// delete keeps (such as the profile's name and picture) are sent, then
  /// delete on the server and reload without asking. Returns false, having
  /// changed nothing, when a reset was already waiting.
  Future<bool> deleteProfileDataOnServer() {
    return _resetProfileOnServer((syncClient, _) async {
      await syncClient.deleteProfileData();
      await reloadProfileFromServer();
    });
  }

  Future<bool> _resetProfileOnServer(
    Future<void> Function(SyncClient syncClient, String profileId) reset,
  ) async {
    final profileId = await _activeProfileId();
    try {
      await _synchronize(profileId);
    } on SyncResetPending catch (reset) {
      await _reportReset(profileId, reset.kind);
      return false;
    }
    await reset(await _buildSyncClient(), profileId);
    return true;
  }

  /// The user chose to keep this device's copy of the active profile after
  /// a reset. It stops syncing with this server, with its data and queued
  /// changes kept, until they choose [reloadProfileFromServer].
  Future<void> keepDeviceCopy() async {
    await _resetStore.setKeptOnDevice(await _activeProfileId(), true);
  }

  /// The user chose the server's household source list after a household
  /// sources reset: this device's queued source changes are dropped and its
  /// sources replaced with the server's.
  Future<void> reloadHouseholdSourcesFromServer() async {
    final profileId = await _activeProfileId();
    final syncClient = await _buildSyncClient();
    final server = await syncClient.fetchGenerations();
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
    );
    await syncService.discardQueuedOperations(
      entityTypes: LocalSyncService.sourceEntityTypes,
      kind: 'householdSourcesReloadedFromServer',
      reason: 'replaced by the server copy after a reset',
    );
    await syncService.reloadSourcesFromServer();
    await _resetStore.setHouseholdSourcesGeneration(
      profileId,
      server.householdSources,
    );
  }

  /// The user chose to keep this device's sources after a household sources
  /// reset: the device stops using household sources, which keeps its
  /// current list as its own, as turning the setting off does.
  Future<void> stopUsingHouseholdSources() async {
    await database.setSetting(
      key: HomeSnapshotService.useHouseholdSourcesKey,
      value: 'false',
    );
    await _resetStore.setHouseholdSourcesGeneration(
      await _activeProfileId(),
      null,
    );
  }

  /// Sends everything a newly added profile changed while it was only on
  /// this device, then syncs normally. Ordinary sync sends one batch of
  /// queued changes per run; this keeps going while batches still shrink
  /// the queue, so the profile's whole history arrives at once.
  Future<void> uploadAddedProfile() async {
    final activeProfileId = await _activeProfileId();
    final syncService = await _buildSyncService(profileId: activeProfileId);
    Future<int> queued() async =>
        (await database.getCounts(profileId: activeProfileId)).queuedOperations;
    var remaining = await queued();
    try {
      while (remaining > 0) {
        await syncService.pushQueuedOperations();
        final after = await queued();
        if (after >= remaining) break;
        remaining = after;
      }
    } on SyncClientException catch (error) {
      if (!error.profileNotFound) rethrow;
      await _keepOnDeviceOnly(activeProfileId);
      return;
    } on SyncResetPending catch (reset) {
      await _reportReset(activeProfileId, reset.kind);
      return;
    }
    await synchronizeNow();
  }

  /// The server has no profile with this id, usually because it was
  /// deleted there. Rather than retry forever, or delete the data here (a
  /// deletion on another device may have been a mistake), the profile goes
  /// back to device-only with its data, queued so that adding it to a
  /// server again sends all of it.
  Future<void> _keepOnDeviceOnly(String profileId) async {
    final profile = await SessionBootstrapService.keepOnDeviceOnly(
      database,
      profileId,
    );
    if (profile != null) onProfileRemovedFromServer?.call(profile);
  }

  Future<bool> _isDeviceOnly(String profileId) {
    return SessionBootstrapService.isDeviceOnlyProfile(database, profileId);
  }

  /// Not for a profile only on this device, nor one whose copy here the
  /// user kept apart after a reset.
  Future<bool> _syncsWithServer(String profileId) async =>
      !await _isDeviceOnly(profileId) &&
      !await _resetStore.isKeptOnDevice(profileId);

  /// Whether the server shares one source list across the household and
  /// this device has opted into it.
  Future<bool> _sharesHouseholdSources() async {
    final settings = _parseAccountSettings(
      await database.getSetting(
        SessionBootstrapService.serverAccountSettingsKey,
      ),
    );
    return settings.householdSources && await _shouldSyncSources();
  }

  Future<HouseholdSourceMergeResult> mergeHouseholdSourcesOnOptIn() async {
    final syncService = await _buildSyncService(syncSources: true);
    return syncService.mergeHouseholdSourcesOnOptIn();
  }

  Future<LocalSyncService> _buildSyncService({
    String? profileId,
    bool? syncSources,
  }) async {
    final activeProfileId = profileId ?? await _activeProfileId();
    final syncClient = await _buildSyncClient();

    return LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: activeProfileId,
      syncSources: syncSources ?? await _shouldSyncSources(),
    );
  }

  /// Fetches the profile's share secret once and keeps it, so share
  /// codes can be built offline. A failure leaves it missing for the
  /// next sync to retry, rather than failing a sync that has already
  /// succeeded.
  Future<void> _fetchShareSecretIfMissing(String profileId) async {
    final store = ProfileShareSecretStore(database);
    if (await store.read(profileId) != null) return;
    try {
      final syncClient = await _buildSyncClient();
      await store.save(
        profileId,
        await syncClient.getShareSecret(profileId: profileId),
      );
    } on Exception {
      return;
    }
  }

  Future<String> _activeProfileId() async {
    return await profileIdProvider() ?? 'flutter-demo-profile';
  }

  Future<String> _cursorKey(String profileId) async {
    final serverInstanceId =
        await database.getSetting(
          SessionBootstrapService.serverInstanceIdKey,
        ) ??
        'local';
    return 'sync.lastCursor.$serverInstanceId.$profileId';
  }

  Future<bool> _shouldSyncSources() async {
    final settingsRaw = await database.getSetting(
      SessionBootstrapService.serverAccountSettingsKey,
    );
    final accountSettings = _parseAccountSettings(settingsRaw);
    if (!accountSettings.householdSources) return true;

    final rawOptIn = await database.getSetting(
      HomeSnapshotService.useHouseholdSourcesKey,
    );
    return rawOptIn == 'true' || rawOptIn == '1';
  }

  AccountSettingsSnapshot _parseAccountSettings(String? raw) {
    if (raw == null || raw.isEmpty) return AccountSettingsSnapshot.defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AccountSettingsSnapshot.fromJson(
          decoded.cast<String, Object?>(),
        );
      }
    } catch (_) {
      return AccountSettingsSnapshot.defaults;
    }
    return AccountSettingsSnapshot.defaults;
  }

  Future<SyncClient> _buildSyncClient() async {
    final config = await serverConnectionService.requestConfig();
    final deviceId = await deviceIdProvider();
    return SyncClient(
      baseUrl: config.serverBaseUrl,
      deviceId: deviceId,
      authTokenProvider: () async => authService.currentState.token,
      accountIdProvider: () async => authService.currentState.accountId,
      profileIdProvider: profileIdProvider,
      httpClient: _httpClient,
    );
  }
}
