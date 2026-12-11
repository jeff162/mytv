// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../auth/auth_service.dart';
import '../local/local_database.dart';
import '../server/server_connection_service.dart';
import '../session/session_bootstrap.dart';
import '../session/session_models.dart';
import '../home/home_snapshot_service.dart';
import 'local_sync_service.dart';
import 'sync_client.dart';
import 'sync_collisions.dart';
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
    this.onChangesRefused,
    this.onProfileJoinedServer,
    this.onProfileJoinRefused,
    ServerConnectionService? serverConnectionService,
    // For tests: the default connection sends through it.
    http.Client? httpClient,
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(
             database: database,
             authState: () => authService.currentState,
             httpClient: httpClient,
           );

  final LocalDatabase database;
  final AuthService authService;
  final Future<String> Function() deviceIdProvider;
  final Future<String?> Function() profileIdProvider;
  final ServerConnectionService serverConnectionService;

  /// Called when the server turns out not to have the active profile, after
  /// it has been made device-only again (see [_keepOnDeviceOnly]).
  final void Function(AppProfile profile)? onProfileRemovedFromServer;

  /// Called when a sync stopped because the server's data was reset, or
  /// because this device was away too long, and the user has to choose
  /// between this device's copy and the server's.
  final void Function(PendingSyncReset reset)? onResetPending;

  /// Told, in words for the user, about changes of this device's that the
  /// server refused and the device dropped (see
  /// [LocalSyncService.onChangesRefused]).
  final void Function(String detail)? onChangesRefused;

  /// Called for each profile [joinWaitingProfiles] put on the server.
  final void Function(AppProfile profile, String serverName)?
  onProfileJoinedServer;

  /// Called when the server refused a waiting profile, after it has been
  /// made private, with the server's reason.
  final void Function(AppProfile profile, String serverName, String reason)?
  onProfileJoinRefused;

  /// How many times a sync pulls, compares and sends again after the
  /// server refuses changes that collide with ones made while it synced.
  /// Each pass holds what it finds for the user, so a second is normally
  /// the last; the bound only stops a busy server keeping a sync going.
  static const _maxSendAttempts = 3;

  SyncResetStore get _resetStore => SyncResetStore(database);

  static const _nothingSeeded = ProfileSnapshotSeedResult(
    shows: 0,
    sources: 0,
    recommendations: 0,
    contacts: 0,
  );

  /// Joins any profile waiting to join first, so one that is active then
  /// syncs in the same run and takes what the server adds (such as
  /// household sources).
  Future<void> synchronizeNow() async {
    await joinWaitingProfiles();
    await registerPrivateProfiles();
    await bootstrapActiveProfileFromServer();
  }

  /// Registers each private profile on this device with the server by
  /// identity only (name, picture and device name), so the household can
  /// send to it and it can send; its data stays here. Each sync sends it
  /// again, which also carries a rename or a new picture. Only on the
  /// server this device knows ([ServerConnectionService.settledClient]); a
  /// server that cannot be reached fails the sync as usual, and a refusal
  /// is logged and left for the next sync.
  Future<void> registerPrivateProfiles() async {
    final profiles = await SessionBootstrapService.privateProfiles(database);
    if (profiles.isEmpty) return;
    final config = await serverConnectionService.stableConfig();
    if (config.serverBaseUrl.trim().isEmpty) return;
    for (final profile in profiles) {
      try {
        final client = await _buildSyncClient(profileId: profile.id);
        await client.registerPrivateProfile(profile);
      } on SyncClientException catch (error) {
        if (error.statusCode < 400 || error.statusCode >= 500) rethrow;
        debugPrint('Server refused private profile ${profile.id}: $error');
      }
    }
  }

  /// Removes a private profile's registration from the server, when the
  /// profile is deleted on this device. Best effort: a registration left
  /// behind can be removed from the web.
  Future<void> unregisterPrivateProfile(String profileId) async {
    try {
      final config = await serverConnectionService.stableConfig();
      if (config.serverBaseUrl.trim().isEmpty) return;
      final client = await _buildSyncClient(profileId: profileId);
      await client.unregisterPrivateProfile(profileId);
    } catch (error) {
      debugPrint('Could not remove private profile $profileId: $error');
    }
  }

  /// Puts each profile waiting to join (on this device alone and not
  /// private; see [AppProfile.private]) on the server, active or not,
  /// because the add sends everything queued for it in one request.
  /// - A server that cannot be reached, or is not the one this device
  ///   knows (see [ServerConnectionService.settledClient]), leaves the
  ///   profiles waiting, and the error goes to the caller like any sync's,
  ///   so the retry gap applies.
  /// - A refusal (a 4xx answer) would only repeat, so the profile is made
  ///   private and the user told; choosing Sync with server in the editor
  ///   tries again. Any other failure leaves it waiting for the next sync.
  Future<void> joinWaitingProfiles() async {
    final waiting = await SessionBootstrapService.waitingToJoinProfiles(
      database,
    );
    if (waiting.isEmpty) return;
    final config = await serverConnectionService.stableConfig();
    if (config.serverBaseUrl.trim().isEmpty) return;
    final serverName =
        await database.getSetting(ServerConnectionService.serverNameKey) ??
        'the household server';
    for (final profile in waiting) {
      try {
        await addProfileToServer(profile);
      } on SyncClientException catch (error) {
        if (error.statusCode < 400 || error.statusCode >= 500) rethrow;
        await SessionBootstrapService.setProfilePrivate(
          database,
          profile.id,
          private: true,
        );
        onProfileJoinRefused?.call(profile, serverName, error.message);
        continue;
      }
      onProfileJoinedServer?.call(profile, serverName);
    }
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

  /// Sends [profileId]'s unsent changes before the profile is removed from
  /// this device, active or not, with a sync of that profile. Returns
  /// whether nothing is left unsent. Removing goes ahead either way, so a
  /// server that cannot be reached, a reset waiting for the user or a
  /// refusal leaves the changes to be dropped with the profile.
  Future<bool> sendBeforeRemoving(String profileId) async {
    if (!await _syncsWithServer(profileId)) return true;
    if (await database.countQueuedOperations(profileId: profileId) == 0) {
      return true;
    }
    try {
      await _synchronize(profileId);
    } on Object catch (error) {
      debugPrint('Could not send $profileId before removing it: $error');
    }
    return await database.countQueuedOperations(profileId: profileId) == 0;
  }

  /// Pulls the server's changes, compares this device's queued changes
  /// with the server's rows, sends those that do not collide, and
  /// refreshes from the server's rows. Collisions no rule settles are held
  /// for the user (see `sync_collisions.dart`). First it compares the sync
  /// generations this device last synced against with the server's: a
  /// difference means the server's data was restored or wiped since (see
  /// [SyncGenerations]), and the user chooses what happens before anything
  /// is sent or applied.
  Future<ProfileSnapshotSeedResult> _synchronize(String profileId) async {
    final syncClient = await _buildSyncClient(profileId: profileId);
    final known = await _resetStore.profileGeneration(profileId);
    // What this device last synced against goes with the read, so the
    // server can notice a database put back from an older copy, which it
    // answers by raising the generations compared below.
    final reading = await syncClient.fetchGenerations(
      profileGeneration: known,
      cursor: known == null ? null : await _storedCursor(profileId),
      start: known == null ? null : await _resetStore.serverStart(),
    );
    final server = reading.generations;
    // This device has now seen this run, whatever the answer below.
    if (reading.serverStart case final start?) {
      await _resetStore.setServerStart(start);
    }
    if (known != null && known != server.profile) {
      throw const SyncResetPending(SyncResetKind.profileRestored);
    }
    final knownSources = await _resetStore.householdSourcesGeneration(
      profileId,
    );
    // The server replaced the source list this device syncs: restored or
    // cleared the household list, or turned household sources on or off,
    // which changes which list that is. Either way it is checked while
    // sources sync here, shared or not. With no source changes of its own
    // to lose, the device takes the server's list without asking. Otherwise
    // the reset holds back only the sources: shows, recommendations and
    // friends keep syncing while the user decides.
    var syncsSources = await _shouldSyncSources();
    var sourcesReset =
        syncsSources &&
        knownSources != null &&
        knownSources != server.householdSources;
    if (sourcesReset) {
      // Turning household sources on or off is one cause, so whether this
      // device syncs sources at all is read again from the server.
      await database.setSetting(
        key: SessionBootstrapService.serverAccountSettingsKey,
        value: jsonEncode(
          AccountSettingsSnapshot.fromJson(
            await syncClient.fetchAccountSettings(),
          ).toJson(),
        ),
      );
      syncsSources = await _shouldSyncSources();
      sourcesReset = syncsSources;
    }
    final shared = await _sharesHouseholdSources();
    final cursorKey = await _cursorKey(profileId);
    final cursorInt = await _storedCursor(profileId);
    if (sourcesReset &&
        await database.countQueuedOperations(
              profileId: profileId,
              entityTypes: LocalSyncService.sourceEntityTypes,
            ) ==
            0) {
      await LocalSyncService(
        database: database,
        syncClient: syncClient,
        profileId: profileId,
        cursor: cursorInt,
      ).reloadSourcesFromServer();
      sourcesReset = false;
    }
    final syncSources = syncsSources && !sourcesReset;

    // The generations read above are the ones sent, and stored afterwards,
    // so a reset that lands during this sync shows up as a difference on
    // the next one.
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      cursor: cursorInt,
      syncSources: syncSources,
      profileGeneration: server.profile,
      householdSourcesGeneration: shared && syncSources
          ? server.householdSources
          : null,
      onChangesRefused: onChangesRefused,
    );

    // A device that missed changes the server no longer holds cannot
    // compare: with changes of its own it asks its user before applying
    // anything, and without any it reloads the server's rows.
    final hasQueued =
        await database.countQueuedOperations(
          profileId: profileId,
          excludeEntityTypes: syncSources
              ? const {}
              : LocalSyncService.sourceEntityTypes,
        ) >
        0;
    var pull = await syncService.pullAndApply(
      since: cursorInt,
      applyAfterGap: !hasQueued,
    );
    if (pull.snapshotRequired && hasQueued) {
      throw const SyncResetPending(SyncResetKind.deviceAway);
    }
    syncService.cursor = pull.cursor;

    ProfileSnapshot? snapshot;
    for (var attempt = 1; ; attempt++) {
      snapshot = await syncClient.fetchSnapshot();
      await syncService.holdCollisions(snapshot);
      final pushed = await syncService.pushQueuedOperations();
      // Rows read before sending are stale once the server took changes.
      if (pushed.applied > 0 || pushed.conflicted) snapshot = null;
      if (!pushed.conflicted || attempt == _maxSendAttempts) break;
      pull = await syncService.pullAndApply(since: syncService.cursor);
      syncService.cursor = pull.cursor;
    }

    final seedResult = await syncService.seedFromServerSnapshot(
      authoritative: pull.snapshotRequired,
      snapshot: snapshot,
    );
    await database.setSetting(
      key: cursorKey,
      value: syncService.cursor.toString(),
    );
    await syncService.acknowledgePulledCursor(cursor: syncService.cursor);
    await _resetStore.setProfileGeneration(profileId, server.profile);
    if (!sourcesReset) {
      await _resetStore.setHouseholdSourcesGeneration(
        profileId,
        syncsSources ? server.householdSources : null,
      );
    }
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
    final server = (await syncClient.fetchGenerations()).generations;
    final cursorKey = await _cursorKey(profileId);
    final cursorInt = await _storedCursor(profileId);
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      cursor: cursorInt,
      syncSources: await _shouldSyncSources(),
    );
    await syncService.discardQueuedOperations(
      kind: 'reloadedFromServer',
      reason: 'replaced by the server copy after a reset',
    );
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
      await _shouldSyncSources() ? server.householdSources : null,
    );
    await _resetStore.setKeptOnDevice(profileId, false);
  }

  /// Replace for the active profile on the server: syncs first, so changes
  /// to what the backup does not replace are not lost, then has the server
  /// replace the profile's data with [backup] and reloads this device's
  /// copy from it without asking, because this device chose the reset.
  /// Returns false, having changed nothing, when a
  /// reset was already waiting; the user is asked about that one first.
  Future<bool> replaceProfileOnServer(Map<String, Object?> backup) {
    return _resetProfileOnServer((syncClient, profileId) async {
      await syncClient.importBackup(backup: backup, strategy: 'replace');
      await reloadProfileFromServer();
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
    final server = (await syncClient.fetchGenerations()).generations;
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      cursor: await _storedCursor(profileId),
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

  /// The active profile's rows with changes held for the user to decide
  /// (see `sync_collisions.dart`).
  Future<List<HeldRow>> heldRows() async =>
      (await _buildSyncService()).heldRows();

  /// The user kept this device's version of [row]. The caller requests a
  /// sync to send it.
  Future<void> keepThisDevicesVersion(HeldRow row) async =>
      (await _buildSyncService()).keepThisDevicesVersion(row);

  /// The user chose the other version of [row] over this device's.
  Future<void> useOtherVersion(HeldRow row) async =>
      (await _buildSyncService()).useOtherVersion(row);

  /// Whether choosing [profileId] means joining it: it is on the connected
  /// server, and this device has never synced it there and holds nothing
  /// for it. A profile it already holds (one it moved back to this server
  /// with, say) syncs as usual instead, so nothing it holds is overwritten.
  Future<bool> needsJoin(String profileId) async {
    if (await database.getSetting(
          SessionBootstrapService.serverInstanceIdKey,
        ) ==
        null) {
      return false;
    }
    if (!await _syncsWithServer(profileId)) return false;
    if (await database.getSetting(await _cursorKey(profileId)) != null) {
      return false;
    }
    final counts = await database.getCounts(profileId: profileId);
    return counts.shows == 0 &&
        counts.sources == 0 &&
        counts.recommendations == 0 &&
        counts.contacts == 0 &&
        counts.queuedOperations == 0;
  }

  /// Joins a profile on the server: reads its rows, cursor and generations
  /// together and stores them in one transaction, so the device holds the
  /// whole profile and knows where it stands, or nothing changed and the
  /// caller says joining did not work. It does not make the profile
  /// active; the caller does that once this returns.
  Future<void> joinProfile(String profileId) async {
    final syncClient = await _buildSyncClient(profileId: profileId);
    final snapshot = await syncClient.fetchSnapshot();
    final shared = await _sharesHouseholdSources();
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      cursor: snapshot.cursor,
      syncSources: await _shouldSyncSources(),
    );
    await syncService.storeJoinedSnapshot(
      snapshot,
      settings: {
        await _cursorKey(profileId): '${snapshot.cursor}',
        await _resetStore.profileGenerationKey(profileId):
            '${snapshot.generations.profile}',
        if (shared)
          await _resetStore.householdSourcesGenerationKey(profileId):
              '${snapshot.generations.householdSources}',
      },
    );
    // Acknowledging the cursor registers this device. The profile is
    // joined whether or not this lands: the next sync acknowledges again,
    // and until then the gap rule protects what this device missed.
    try {
      await syncService.acknowledgePulledCursor(cursor: snapshot.cursor);
    } on Exception {
      // Left for the next sync.
    }
  }

  /// Adds a profile made on this device to the server in one step: the
  /// profile, everything queued for it and this device's record arrive
  /// together, or nothing does and the profile stays device-only.
  /// Afterwards it counts as a server profile here. It does not make the
  /// profile active.
  Future<void> addProfileToServer(AppProfile profile) async {
    final syncClient = await _buildSyncClient(profileId: profile.id);
    final shared = await _sharesHouseholdSources();
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profile.id,
      cursor: 0,
      syncSources: await _shouldSyncSources(),
      householdSourcesGeneration: shared
          ? await _resetStore.householdSourcesGeneration(profile.id)
          : null,
    );
    final (:response, :householdSourcesRefused) = await syncService
        .addProfileToServer(
          await SessionBootstrapService.serverProfileFields(database, profile),
        );
    await database.setSetting(
      key: await _cursorKey(profile.id),
      value: '${response.cursor}',
    );
    await _resetStore.setProfileGeneration(
      profile.id,
      response.generations.profile,
    );
    if (!householdSourcesRefused) {
      await _resetStore.setHouseholdSourcesGeneration(
        profile.id,
        await _shouldSyncSources()
            ? response.generations.householdSources
            : null,
      );
    }
    await SessionBootstrapService.recordProfileOnServer(
      database,
      AppProfile.fromJson(response.profile),
    );
    if (householdSourcesRefused) {
      await _reportReset(profile.id, SyncResetKind.householdSourcesRestored);
    }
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
      cursor: await _storedCursor(activeProfileId),
      syncSources: syncSources ?? await _shouldSyncSources(),
    );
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

  /// How far into the profile's sync log this device has applied changes
  /// from the connected server; 0 before its first sync there.
  Future<int> _storedCursor(String profileId) async =>
      int.tryParse(
        await database.getSetting(await _cursorKey(profileId)) ?? '',
      ) ??
      0;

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

  /// A client acting as the active profile, or as [profileId] for work on
  /// a profile that is not active yet (joining or adding it), for the
  /// settled server only (see [ServerConnectionService.settledClient]).
  Future<SyncClient> _buildSyncClient({String? profileId}) async {
    final server = await serverConnectionService.settledClient();
    final deviceId = await deviceIdProvider();
    return SyncClient(
      server: server,
      deviceId: deviceId,
      authTokenProvider: () async => authService.currentState.token,
      accountIdProvider: () async => authService.currentState.accountId,
      profileIdProvider: profileId == null
          ? profileIdProvider
          : () async => profileId,
    );
  }
}
