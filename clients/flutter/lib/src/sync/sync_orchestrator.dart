// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../device/device_identity_service.dart';
import '../local/local_database.dart';
import '../local/title_freshness.dart';
import '../server/server_connection_service.dart';
import '../session/session_bootstrap.dart';
import '../session/session_models.dart';
import 'local_sync_service.dart';
import 'sync_client.dart';
import 'sync_collisions.dart';
import 'sync_reset_store.dart';
import 'sync_types.dart';
import 'title_sync.dart';

class SyncOrchestrator {
  SyncOrchestrator({
    required this.database,
    required this.deviceIdProvider,
    required this.profileIdProvider,
    this.onProfileRemovedFromServer,
    this.onProfileTakenLocalElsewhere,
    this.onResetPending,
    this.onChangesRefused,
    this.onProfileJoinedServer,
    this.onProfileJoinRefused,
    this.onHouseholdSourcesUnavailable,
    this.titleHolderProvider = _keylessHolder,
    ServerConnectionService? serverConnectionService,
    // For tests: the default connection sends through it.
    http.Client? httpClient,
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(database: database, httpClient: httpClient);

  final LocalDatabase database;
  final Future<String> Function() deviceIdProvider;
  final Future<String?> Function() profileIdProvider;
  final ServerConnectionService serverConnectionService;

  /// This device's watch region and whether it has a TMDB key, which decide
  /// the copies of titles it takes from the server.
  final Future<TitleHolder> Function() titleHolderProvider;

  static Future<TitleHolder> _keylessHolder() async =>
      const TitleHolder(watchRegion: 'US', asksTmdb: false);

  /// Called when the server turns out not to have the active profile, after
  /// it has been made device-only again (see [_keepOnDeviceOnly]).
  final void Function(AppProfile profile)? onProfileRemovedFromServer;

  /// The active profile was taken off this device because the device it
  /// belonged to took it local (see
  /// [SessionBootstrapService.dropProfileTakenLocal]). [profile] is as this
  /// device had it, so it may say the profile belonged to this device, if
  /// the web app gave it to the other device while this one was away.
  final void Function(AppProfile profile)? onProfileTakenLocalElsewhere;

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

  /// Called for a private profile that turned Household Sources on when no
  /// list was left to use and none had reached this device, after it went
  /// back to its own list. One with a copy here is asked about it instead
  /// ([SessionBootstrapService.setHouseholdSourcesAside]).
  final void Function(AppProfile profile)? onHouseholdSourcesUnavailable;

  SyncResetStore get _resetStore => SyncResetStore(database);

  static const _nothingSeeded = ProfileSnapshotSeedResult(
    shows: 0,
    sources: 0,
    recommendations: 0,
    contacts: 0,
  );

  /// Joins any profile waiting to join first, so one that is active then
  /// syncs in the same run and takes what the server adds (such as
  /// household sources). Before that, changes to the household list made by a
  /// profile here that has left it, which the server takes only from a
  /// profile it still counts as using the list.
  Future<void> synchronizeNow() async {
    await _sendHeldHouseholdLeaves();
    await joinWaitingProfiles();
    await registerPrivateProfiles();
    await bootstrapActiveProfileFromServer();
  }

  /// Registers each private profile on this device with the server by
  /// identity only (name, picture and device name), so the household can
  /// send to it and it can send; its data stays here. With it goes whether
  /// it uses the household source list, which lets it sync that list and
  /// keeps the list there. A server with no list left refuses that, and this
  /// device's copy is set aside for the user to decide on. Each sync sends it
  /// again, which also carries a rename or a new picture. Only on the
  /// server this device knows ([ServerConnectionService.settledClient]); a
  /// server that cannot be reached fails the sync as usual, and a refusal
  /// is logged and left for the next sync.
  Future<void> registerPrivateProfiles() async {
    final profiles = await SessionBootstrapService.privateProfiles(database);
    if (profiles.isEmpty) return;
    final config = await serverConnectionService.stableConfig();
    if (config.serverBaseUrl.trim().isEmpty) return;
    var listGone = false;
    for (final profile in profiles) {
      try {
        final uses =
            profile.sharesHouseholdSources ||
            await _resetStore.householdLeaveHeld(profile.id);
        final granted = await _register(profile, useHouseholdSources: uses);
        listGone |= profile.sharesHouseholdSources && !granted;
      } on SyncClientException catch (error) {
        if (error.statusCode < 400 || error.statusCode >= 500) rethrow;
        debugPrint('Server refused private profile ${profile.id}: $error');
      }
    }
    if (listGone) await _setHouseholdSourcesAside();
  }

  /// Registers [profile], and returns whether its use of the household
  /// source list was granted.
  Future<bool> _register(
    AppProfile profile, {
    required bool useHouseholdSources,
  }) async {
    final client = await _buildSyncClient(profileId: profile.id);
    final answer = await client.registerPrivateProfile(
      profile,
      useHouseholdSources: useHouseholdSources,
    );
    await _resetStore.setHouseholdUsedElsewhere(
      profile.id,
      answer.usedElsewhere,
    );
    return answer.granted;
  }

  Future<void> _setHouseholdSourcesAside() async =>
      (await SessionBootstrapService.setHouseholdSourcesAside(
        database,
      )).forEach(onHouseholdSourcesUnavailable ?? (_) {});

  /// Sends the changes to the household source list still queued by each
  /// profile on this device alone that has since left it, acting as that
  /// profile, and only then tells the server it left. It is told whatever
  /// became of the changes, as for a server profile, whose leave follows
  /// them in the same sync: any the server did not take wait for a profile
  /// here that uses the list. An unreachable server leaves both for the next
  /// sync.
  Future<void> _sendHeldHouseholdLeaves() async {
    for (final profile in await SessionBootstrapService.deviceOnlyProfiles(
      database,
    )) {
      if (!await _resetStore.householdLeaveHeld(profile.id)) continue;
      if ((await serverConnectionService.stableConfig()).serverBaseUrl
          .trim()
          .isEmpty) {
        return;
      }
      try {
        if (await _register(profile, useHouseholdSources: true)) {
          await _synchronizeHousehold(profile.id);
        } else if (!await SessionBootstrapService.householdSourcesUsedHere(
          database,
        )) {
          // The list is gone, and so is any use for the changes to it.
          await database.deleteAllProfileData(householdSourceScopeId);
        }
        await _register(profile, useHouseholdSources: false);
      } on SyncResetPending {
        await _register(profile, useHouseholdSources: false);
      } on SyncClientException catch (error) {
        if (error.statusCode < 400 || error.statusCode >= 500) rethrow;
        debugPrint('Household leave of ${profile.id} was refused: $error');
      }
      await _resetStore.setHouseholdLeaveHeld(profile.id, false);
      await _dropUnusedHouseholdList(profile.id);
    }
  }

  /// Syncs the household source list's log acting as [profileId]. A server
  /// that no longer counts the profile as using the list (it left elsewhere,
  /// or its registration was removed) leaves this device's changes waiting
  /// for a profile that does.
  Future<void> _synchronizeHousehold(String profileId) async {
    try {
      await _synchronizeLog(profileId, household: true);
    } on SyncClientException catch (error) {
      if (!error.householdSourcesNotUsed) rethrow;
    }
  }

  /// Removes a private profile's registration from the server, when the
  /// profile is deleted on this device, and this device's copy of the
  /// household source list if it was the last here to use it. Best effort: a
  /// registration left behind can be removed from the web.
  Future<void> unregisterPrivateProfile(String profileId) async {
    try {
      await _dropUnusedHouseholdList(profileId);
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
  /// - One whose user has yet to say what to do with a household source list
  ///   that is gone waits for the answer, which decides what its own list
  ///   holds. A server that has lost the list since raises that question.
  Future<void> joinWaitingProfiles() async {
    final waiting = await SessionBootstrapService.waitingToJoinProfiles(
      database,
    );
    if (waiting.isEmpty) return;
    final config = await serverConnectionService.stableConfig();
    if (config.serverBaseUrl.trim().isEmpty) return;
    final serverName =
        await database.getSetting(ServerConnectionService.serverNameKey) ??
        'the server';
    for (final AppProfile(:id) in waiting) {
      // Read again, as an earlier one may have set the household copy aside.
      final profile = await SessionBootstrapService.storedProfile(database, id);
      if (profile == null || profile.householdSourcesAside != null) continue;
      try {
        await addProfileToServer(profile);
      } on SyncClientException catch (error) {
        if (error.statusCode < 400 || error.statusCode >= 500) rethrow;
        if (error.householdSourcesGone) {
          await _setHouseholdSourcesAside();
          continue;
        }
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
    if (await _isDeviceOnly(activeProfileId)) {
      await _synchronizePrivate(activeProfileId);
      return _nothingSeeded;
    }
    if (!await _syncsWithServer(activeProfileId)) return _nothingSeeded;
    try {
      return await _synchronize(activeProfileId);
    } on SyncClientException catch (error) {
      if (!error.profileNotFound) rethrow;
      final profile = await SessionBootstrapService.storedProfile(
        database,
        activeProfileId,
      );
      if (profile != null &&
          await SessionBootstrapService.takenLocalElsewhere(
            database,
            takenLocalBy: error.takenLocalBy,
          )) {
        await SessionBootstrapService.dropProfileTakenLocal(
          database,
          activeProfileId,
        );
        onProfileTakenLocalElsewhere?.call(profile);
        return _nothingSeeded;
      }
      await _keepOnDeviceOnly(activeProfileId);
      return _nothingSeeded;
    } on SyncResetPending catch (reset) {
      await _reportReset(activeProfileId, reset.kind);
      return _nothingSeeded;
    }
  }

  /// Takes [profileId], a server profile that belongs to this device, local
  /// to this device: a sync first, so this device holds the other devices'
  /// latest changes, then the server keeps only its registration for
  /// household sends (`server/services/profileTakeLocal.ts`), and then it
  /// becomes private here. One using the household source list goes on using
  /// it. Its queue is replaced by a create
  /// of everything it has, as for any profile the server no longer has
  /// ([SessionBootstrapService.keepOnDeviceOnly]), so Sync with server later
  /// puts it all back. Any failure before the server's answer, such as a
  /// server that cannot be reached, leaves the profile as it was and goes
  /// to the caller.
  Future<void> takeProfileLocal(String profileId) async {
    await _synchronize(profileId);
    await (await _buildSyncClient(profileId: profileId)).takeProfileLocal();
    await database.transaction(() async {
      await database.deleteQueuedOperations(profileId: profileId);
      await SessionBootstrapService.keepOnDeviceOnly(database, profileId);
    });
  }

  /// The sync of a profile on this device alone: the household source list's
  /// log, while it uses that list. Nothing else of it is on the server. Its
  /// registration lets it sync that log, so a server without one yet leaves
  /// it for a sync that registers it first ([synchronizeNow]).
  Future<void> _synchronizePrivate(String profileId) async {
    if (!await _sharesHouseholdSources(profileId)) {
      await _dropUnusedHouseholdList(profileId);
      return;
    }
    if ((await serverConnectionService.stableConfig()).serverBaseUrl
        .trim()
        .isEmpty) {
      return;
    }
    try {
      await _synchronizeHousehold(profileId);
    } on SyncClientException catch (error) {
      if (!error.profileNotFound) rethrow;
    } on SyncResetPending catch (reset) {
      await _reportReset(profileId, reset.kind);
    }
  }

  /// Sends [profileId]'s unsent changes before the profile is removed from
  /// this device, active or not, with a sync of that profile. Returns
  /// whether nothing is left unsent. Removing goes ahead either way, so a
  /// server that cannot be reached, a reset waiting for the user or a
  /// refusal leaves the changes to be dropped with the profile. For a
  /// private profile it sends the changes to the household source list, the
  /// only ones of it that go anywhere.
  Future<bool> sendBeforeRemoving(String profileId) async {
    if (await _isDeviceOnly(profileId)) {
      if (await database.countQueuedOperations(
            profileId: householdSourceScopeId,
          ) ==
          0) {
        return true;
      }
      try {
        await _synchronizePrivate(profileId);
        await _sendHeldHouseholdLeaves();
      } on Object catch (error) {
        debugPrint('Could not send $profileId before removing it: $error');
      }
      return true;
    }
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

  /// Syncs [profileId]'s log, and the household source list's log (see
  /// [_synchronizeLog]) while the profile uses that list here or changes to
  /// it wait to be sent. The household log goes first, so changes made to
  /// the list are sent while the server still counts the profile as using
  /// it, unless a join waits to be sent: the server takes the list's
  /// changes only after it. A join pulled from elsewhere also brings the
  /// household log in after the profile's. A household reset waiting for
  /// the user holds back only the household list.
  Future<ProfileSnapshotSeedResult> _synchronize(String profileId) async {
    final joinWaiting = await _householdChangeWaiting(profileId) == true;
    var householdSynced = false;
    SyncResetPending? householdReset;
    Future<void> syncHousehold() async {
      householdSynced = true;
      try {
        await _synchronizeHousehold(profileId);
      } on SyncResetPending catch (reset) {
        householdReset = reset;
      }
    }

    if (!joinWaiting && await _syncsHousehold(profileId)) {
      await syncHousehold();
    }
    final result = await _synchronizeLog(profileId, household: false);
    if (!householdSynced && await _syncsHousehold(profileId)) {
      await syncHousehold();
    }
    await _dropUnusedHouseholdList(profileId);
    if (householdReset case final reset?) throw reset;
    return result;
  }

  /// Whether a sync of [profileId] includes the household log: the profile
  /// uses the list here, or changes to it wait to be sent.
  Future<bool> _syncsHousehold(String profileId) async =>
      await _sharesHouseholdSources(profileId) ||
      await database.countQueuedOperations(profileId: householdSourceScopeId) >
          0;

  Future<bool> _sharesHouseholdSources(String profileId) async =>
      (await SessionBootstrapService.storedProfile(
        database,
        profileId,
      ))?.sharesHouseholdSources ??
      false;

  /// The newest unsent join (true) or leave (false) of [profileId], or null
  /// when none waits.
  Future<bool?> _householdChangeWaiting(String profileId) async {
    bool? waiting;
    for (final item in await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
      entityTypes: const {'profile'},
    )) {
      final payload = jsonDecode(item.payloadJson ?? '{}');
      if (payload is Map && payload['useHouseholdSources'] is bool) {
        waiting = payload['useHouseholdSources'] as bool;
      }
    }
    return waiting;
  }

  /// Drops this device's copy of the household source list once none of
  /// its profiles ([syncedProfileId], the one just synced, among them) uses
  /// it and nothing for it waits to be sent, so the server has applied the
  /// last leave. Joining again loads it afresh.
  Future<void> _dropUnusedHouseholdList(String syncedProfileId) async {
    if (await _sharesHouseholdSources(syncedProfileId) ||
        await SessionBootstrapService.householdSourcesUsedHere(database)) {
      return;
    }
    if (await database.countQueuedOperations(
          profileId: householdSourceScopeId,
        ) >
        0) {
      return;
    }
    for (final profile in await SessionBootstrapService.addedServerProfiles(
      database,
    )) {
      if (await _householdChangeWaiting(profile.id) != null) return;
    }
    await database.deleteAllProfileData(householdSourceScopeId);
  }

  /// Pulls the server's changes to one log, the profile's or the household
  /// source list's ([household]), sends this device's queued changes, and
  /// refreshes from the server's rows. The profile's titles are exchanged
  /// around that refresh (see `title_sync.dart`). Changes the server refuses
  /// as collisions no rule settles are held for the user (see
  /// `sync_collisions.dart`). First it compares the sync
  /// generation this device last synced the log against with the server's:
  /// a difference means the server's data was restored or wiped since (see
  /// [SyncGenerations]), and the user chooses what happens before anything
  /// is sent or applied. A replaced household list with no changes of this
  /// device's to lose is taken without asking.
  Future<ProfileSnapshotSeedResult> _synchronizeLog(
    String profileId, {
    required bool household,
  }) async {
    final logId = household ? householdSourceScopeId : profileId;
    final syncClient = await _buildSyncClient(
      profileId: profileId,
      household: household,
    );
    final known = household
        ? await _resetStore.householdSourcesGeneration(logId)
        : await _resetStore.profileGeneration(logId);
    final cursorKey = await _cursorKey(logId);
    final cursorInt = await _storedCursor(logId);
    // What this device last synced the log against goes with the read, so
    // the server can notice a database put back from an older copy, which it
    // answers by raising the generations compared below. The household log
    // too, as the only one a device with private profiles alone syncs.
    final reading = await syncClient.fetchGenerations(
      generation: known,
      cursor: known == null ? null : cursorInt,
      start: known == null ? null : await _resetStore.serverStart(),
    );
    await _resetStore.setHouseholdUsedElsewhere(
      profileId,
      reading.householdUsedElsewhere,
    );
    final server = reading.generations;
    final generation = household ? server.householdSources : server.profile;
    // This device has now seen this run, whatever the answer below.
    if (reading.serverStart case final start?) {
      await _resetStore.setServerStart(start);
    }
    final resetKind = household
        ? SyncResetKind.householdSourcesRestored
        : SyncResetKind.profileRestored;
    final hasQueued =
        await database.countQueuedOperations(profileId: logId) > 0;
    if (known != null && known != generation) {
      if (household && !hasQueued) {
        await _reloadHouseholdSources(profileId);
        return _nothingSeeded;
      }
      throw SyncResetPending(resetKind);
    }

    // The generation read above is the one sent, and stored afterwards, so
    // a reset that lands during this sync shows up as a difference on the
    // next one.
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: logId,
      cursor: cursorInt,
      profileGeneration: household ? null : server.profile,
      householdSourcesGeneration: household ? server.householdSources : null,
      onChangesRefused: onChangesRefused,
    );

    // A device that missed changes the server no longer holds may not send
    // its own: with changes of its own it asks its user before applying
    // anything, and without any it reloads the server's rows.
    final pull = await syncService.pullAndApply(
      since: cursorInt,
      applyAfterGap: !hasQueued,
    );
    if (pull.snapshotRequired && hasQueued) {
      throw SyncResetPending(household ? resetKind : SyncResetKind.deviceAway);
    }
    syncService.cursor = pull.cursor;

    await syncService.pushQueuedOperations();

    final titles = household
        ? null
        : await _titleSync(syncClient, profileId: profileId);
    // Before the rows are read, because the server works out from the titles
    // sent which movies are available.
    await titles?.sendNewer();

    final seedResult = await syncService.seedFromServerSnapshot(
      authoritative: pull.snapshotRequired,
      ownTitles: await titles?.ownTitles(),
    );
    await database.setSetting(
      key: cursorKey,
      value: syncService.cursor.toString(),
    );
    await syncService.acknowledgePulledCursor(cursor: syncService.cursor);
    if (household) {
      await _resetStore.setHouseholdSourcesGeneration(logId, generation);
    } else {
      await _resetStore.setProfileGeneration(logId, generation);
    }
    await titles?.takeNewer();
    return seedResult;
  }

  Future<void> _reportReset(String profileId, SyncResetKind kind) async {
    final unsynced = await database.countQueuedOperations(
      profileId: kind == SyncResetKind.householdSourcesRestored
          ? householdSourceScopeId
          : profileId,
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
  /// changes are dropped and its copy is replaced with the server's. The
  /// household source list is its own log, which a profile reset leaves
  /// alone.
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
    );
    await syncService.discardQueuedOperations(
      kind: 'reloadedFromServer',
      reason: 'replaced by the server copy after a reset',
    );
    final pullResult = await syncService.pullAndApply(since: cursorInt);
    final titles = await _titleSync(syncClient, profileId: profileId);
    await titles.sendNewer();
    await syncService.seedFromServerSnapshot(
      authoritative: true,
      ownTitles: await titles.ownTitles(),
    );
    await database.setSetting(
      key: cursorKey,
      value: pullResult.cursor.toString(),
    );
    await syncService.acknowledgePulledCursor(cursor: pullResult.cursor);
    await _resetStore.setProfileGeneration(profileId, server.profile);
    await _resetStore.setKeptOnDevice(profileId, false);
    await titles.takeNewer();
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
  /// sources reset: this device's queued changes to it are dropped and its
  /// copy replaced with the server's.
  Future<void> reloadHouseholdSourcesFromServer() async {
    await _reloadHouseholdSources(await _activeProfileId(), discard: true);
  }

  /// Replaces this device's copy of the household source list with the
  /// server's, acting as [profileId], which uses it. [discard] drops the
  /// changes to it waiting here, as the user chose.
  Future<void> _reloadHouseholdSources(
    String profileId, {
    bool discard = false,
  }) async {
    final syncClient = await _buildSyncClient(
      profileId: profileId,
      household: true,
    );
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: householdSourceScopeId,
      cursor: await _storedCursor(householdSourceScopeId),
    );
    if (discard) {
      await syncService.discardQueuedOperations(
        kind: 'householdSourcesReloadedFromServer',
        reason: 'replaced by the server copy after a reset',
      );
    }
    final snapshot = await syncClient.fetchSnapshot();
    await syncService.seedFromServerSnapshot(
      authoritative: true,
      snapshot: snapshot,
    );
    await database.setSetting(
      key: await _cursorKey(householdSourceScopeId),
      value: '${snapshot.cursor}',
    );
    await syncService.acknowledgePulledCursor(cursor: snapshot.cursor);
    await _resetStore.setHouseholdSourcesGeneration(
      householdSourceScopeId,
      snapshot.generations.householdSources,
    );
  }

  /// The active profile's rows with changes held for the user to decide
  /// (see `sync_collisions.dart`), and the household source list's while
  /// the profile uses it.
  Future<List<HeldRow>> heldRows() async {
    final profileId = await _activeProfileId();
    return [
      ...await (await _buildSyncService(profileId)).heldRows(),
      if (await _sharesHouseholdSources(profileId))
        ...await (await _buildSyncService(
          profileId,
          household: true,
        )).heldRows(),
    ];
  }

  /// The user kept this device's version of [row]. The caller requests a
  /// sync to send it.
  Future<void> keepThisDevicesVersion(HeldRow row) async =>
      (await _syncServiceHolding(row)).keepThisDevicesVersion(row);

  /// The user chose the other version of [row] over this device's.
  Future<void> useOtherVersion(HeldRow row) async =>
      (await _syncServiceHolding(row)).useOtherVersion(row);

  /// The service for the log whose queue holds [row]'s changes.
  Future<LocalSyncService> _syncServiceHolding(HeldRow row) async {
    final inHousehold = (await database.getQueuedOperations(
      profileId: householdSourceScopeId,
      limit: null,
    )).any((item) => item.isHeld && item.entityId == row.entityId);
    return _buildSyncService(await _activeProfileId(), household: inHousehold);
  }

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
  /// together, then its titles, and stores them in one transaction, so the device holds the
  /// whole profile and knows where it stands, or nothing changed and the
  /// caller says joining did not work. It does not make the profile
  /// active; the caller does that once this returns.
  Future<void> joinProfile(String profileId) async {
    final syncClient = await _buildSyncClient(profileId: profileId);
    final snapshot = await syncClient.fetchSnapshot();
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profileId,
      cursor: snapshot.cursor,
    );
    final titles = await _titleSync(syncClient, profileId: profileId);
    final downloaded = await titles.downloadNewer();
    // The profile's own source list comes with it; the household list, if
    // it uses that, comes with its first sync.
    await syncService.storeJoinedSnapshot(
      snapshot,
      settings: {
        await _cursorKey(profileId): '${snapshot.cursor}',
        await _resetStore.profileGenerationKey(profileId):
            '${snapshot.generations.profile}',
      },
      storeTitles: () => titles.store(downloaded),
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
    final syncService = LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: profile.id,
      cursor: 0,
    );
    final response = await syncService.addProfileToServer(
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
    await SessionBootstrapService.recordProfileOnServer(
      database,
      AppProfile.fromJson(response.profile),
    );
    // The profile is on the server whether or not this lands: the next sync
    // sends its titles again.
    try {
      await (await _titleSync(syncClient, profileId: profile.id)).sendNewer();
    } on Exception catch (error) {
      debugPrint('Could not send the titles of ${profile.id}: $error');
    }
  }

  Future<TitleSync> _titleSync(
    SyncClient syncClient, {
    required String profileId,
  }) async => TitleSync(
    database: database,
    syncClient: syncClient,
    profileId: profileId,
    device: await titleHolderProvider(),
  );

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

  /// A service for [profileId]'s log, or for the household source list's
  /// acting as [profileId].
  Future<LocalSyncService> _buildSyncService(
    String profileId, {
    bool household = false,
  }) async {
    final logId = household ? householdSourceScopeId : profileId;
    return LocalSyncService(
      database: database,
      syncClient: await _buildSyncClient(
        profileId: profileId,
        household: household,
      ),
      profileId: logId,
      cursor: await _storedCursor(logId),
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

  /// A client acting as the active profile, or as [profileId] for work on
  /// a profile that is not active yet (joining or adding it), for the
  /// settled server only (see [ServerConnectionService.settledClient]).
  /// A [household] client syncs the household source list's log.
  Future<SyncClient> _buildSyncClient({
    String? profileId,
    bool household = false,
  }) async {
    final server = await serverConnectionService.settledClient();
    final deviceId = await deviceIdProvider();
    return SyncClient(
      server: server,
      deviceId: deviceId,
      deviceName: await DeviceIdentityService(
        database: database,
      ).getDeviceName(),
      profileIdProvider: profileId == null
          ? profileIdProvider
          : () async => profileId,
      household: household,
    );
  }
}
