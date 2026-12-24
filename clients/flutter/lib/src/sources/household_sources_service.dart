// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../session/session_bootstrap.dart';
import '../session/session_models.dart';
import '../sync/profile_upload_queue.dart';
import '../sync/sync_reset_store.dart';
import 'source_helper.dart';
import 'source_mutation_service.dart';

/// What the Household Sources join and leave confirmations show, read from
/// this device, so they work offline.
class HouseholdSourcesStatus {
  const HouseholdSourcesStatus({
    required this.householdJoinedAt,
    required this.ownSourceCount,
    required this.ownOnlyCount,
    required this.householdOnlyCount,
    required this.householdInUse,
  });

  final int? householdJoinedAt;

  /// The sources in the profile's own list.
  final int ownSourceCount;

  /// Sources only the profile's own list has, and only the household's,
  /// by name.
  final int ownOnlyCount;
  final int householdOnlyCount;

  /// Whether another profile uses the household list.
  final bool householdInUse;
}

/// Joining and leaving the household source list on this device
/// (ADR-007). The profile's setting change is queued like any profile
/// edit. Joining only switches lists, so it works offline while this
/// device holds the household list. Leaving can add the household's
/// sources to the profile's own: when this device holds the household list
/// it makes that merge itself and queues the rows, so it works offline and
/// the server does not repeat it; otherwise the server makes it, and the
/// next sync brings the result.
///
/// A profile on this device alone keeps its choice here, and its
/// registration tells the server (`SyncOrchestrator.registerPrivateProfiles`).
/// Its own list is only here, so it joins only a list already in use, and
/// this device always makes the merge on leaving. Leaving is also how its
/// user answers for a copy set aside once the list is gone
/// ([SessionBootstrapService.setHouseholdSourcesAside]).
class HouseholdSourcesService {
  HouseholdSourcesService({
    required this.database,
    required this.bootstrapService,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final SessionBootstrapService bootstrapService;
  final Uuid _uuid;

  /// Whether this device holds the household list: it has synced it, and
  /// keeps it while one of its profiles uses it.
  Future<bool> holdsHouseholdList() async =>
      await SyncResetStore(
        database,
      ).householdSourcesGeneration(householdSourceScopeId) !=
      null;

  Future<HouseholdSourcesStatus> status(AppProfile profile) async {
    final own = await database.getSources(profileId: profile.id);
    final household = await database.getSources(
      profileId: profile.householdSourcesAside ?? householdSourceScopeId,
    );
    final ownNames = {for (final source in own) _sourceNameKey(source.name)};
    final householdNames = {
      for (final source in household) _sourceNameKey(source.name),
    };
    return HouseholdSourcesStatus(
      householdJoinedAt: profile.householdJoinedAt,
      ownSourceCount: own.length,
      ownOnlyCount: ownNames.difference(householdNames).length,
      householdOnlyCount: householdNames.difference(ownNames).length,
      householdInUse:
          await SessionBootstrapService.householdSourcesUsedByOthers(
            database,
            profile,
          ),
    );
  }

  /// Joins [profile] to the household list. Returns whether the caller
  /// syncs to bring the list: the server starts it from this profile's
  /// own when no other profile uses it, and a device that does not hold it
  /// has nothing to show yet.
  Future<bool> join(AppProfile profile) async {
    if (await _isDeviceOnly(profile)) {
      await SessionBootstrapService.saveLocalHouseholdSources(
        database,
        profile.id,
        use: true,
        at: DateTime.now().millisecondsSinceEpoch,
      );
      await SyncResetStore(database).setHouseholdLeaveHeld(profile.id, false);
      return !await holdsHouseholdList();
    }
    final listHere =
        await holdsHouseholdList() && (await status(profile)).householdInUse;
    await bootstrapService.saveServerHouseholdSources(
      profile,
      use: true,
      listsSent: false,
      at: DateTime.now().millisecondsSinceEpoch,
    );
    return !listHere;
  }

  /// Leaves the household list: [leave] is `restore` or `copy`, which adds
  /// the household's sources to the profile's own. Returns whether the
  /// server makes that merge, so the caller syncs to bring it.
  Future<bool> leave(AppProfile profile, String leave) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (await _isDeviceOnly(profile)) {
      await database.transaction(() async {
        if (leave == 'copy') {
          await addHouseholdSourcesToOwn(
            database,
            profile.id,
            from: profile.sourceScopeId,
            at: now,
            uuid: _uuid,
          );
        }
        if (profile.sharesHouseholdSources &&
            await database.countQueuedOperations(
                  profileId: householdSourceScopeId,
                ) >
                0) {
          await SyncResetStore(
            database,
          ).setHouseholdLeaveHeld(profile.id, true);
        }
        await SessionBootstrapService.saveLocalHouseholdSources(
          database,
          profile.id,
          use: false,
          at: now,
        );
      });
      return false;
    }
    final mergeHere = leave == 'copy' && await holdsHouseholdList();
    await database.transaction(() async {
      if (mergeHere) {
        await addHouseholdSourcesToOwn(
          database,
          profile.id,
          from: householdSourceScopeId,
          at: now,
          uuid: _uuid,
        );
      }
      await bootstrapService.saveServerHouseholdSources(
        profile,
        use: false,
        leave: leave,
        listsSent: mergeHere,
        at: now,
      );
    });
    return leave == 'copy' && !mergeHere;
  }

  Future<bool> _isDeviceOnly(AppProfile profile) =>
      SessionBootstrapService.isDeviceOnlyProfile(database, profile.id);
}

/// Adds the household's sources, kept here under [from] (the list this device
/// syncs, or a copy set aside), to [profileId]'s own list held here, as the
/// server merges on a leave (server/services/householdSources.ts), and
/// queues the changes: over the source of the same name there, which takes
/// the household's version as an edit of it, or as a copy under a new id.
/// Links follow a source to its place in the own list, and each change is
/// queued after those of the sources it links to
/// ([SourceHelper.linkedFirst]).
Future<void> addHouseholdSourcesToOwn(
  LocalDatabase database,
  String profileId, {
  required String from,
  required int at,
  Uuid uuid = const Uuid(),
}) async {
  final now = at;
  final own = {
    for (final source in await database.getSources(profileId: profileId))
      _sourceNameKey(source.name): source,
  };
  final household = SourceHelper.linkedFirst(
    await database.getSources(profileId: from),
  );
  // A second household source of one name follows the first, so the list
  // keeps one source per name.
  final idByName = <String, String>{};
  final ids = {
    for (final row in household)
      row.id: idByName.putIfAbsent(
        _sourceNameKey(row.name),
        () => own[_sourceNameKey(row.name)]?.id ?? uuid.v4(),
      ),
  };
  String? link(String? id) => id == null ? null : ids[id];
  final editor = SourceMutationService(
    database: database,
    profileIdProvider: () async => profileId,
    uuid: uuid,
  );
  final written = <String>{};
  for (final row in household) {
    final id = ids[row.id]!;
    if (!written.add(id)) continue;
    String? notSelf(String? target) => target == id ? null : target;
    final alias = notSelf(link(row.aliasForSourceId));
    final providedBy = alias != null
        ? null
        : notSelf(link(row.providedBySourceId));
    if (own[_sourceNameKey(row.name)] case final existing?) {
      await editor.updateSource(
        existing,
        at: now,
        name: row.name,
        type: row.type,
        networkName: row.networkName,
        aliasForSourceId: alias,
        providedBySourceId: providedBy,
        suspendedAt: row.suspendedAt,
        isActive: row.isActive,
      );
      continue;
    }
    final copy = LocalSource(
      id: id,
      profileId: profileId,
      name: row.name,
      type: row.type,
      isActive: row.isActive,
      networkName: row.networkName,
      aliasForSourceId: alias,
      providedBySourceId: providedBy,
      suspendedAt: row.suspendedAt,
      updatedAt: now,
    );
    final payload = sourceCreatePayload(copy);
    await database.upsertSource(
      LocalSource(
        id: copy.id,
        profileId: copy.profileId,
        name: copy.name,
        type: copy.type,
        isActive: copy.isActive,
        networkName: copy.networkName,
        aliasForSourceId: copy.aliasForSourceId,
        providedBySourceId: copy.providedBySourceId,
        suspendedAt: copy.suspendedAt,
        updatedAt: now,
        rawJson: jsonEncode(payload),
      ),
    );
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: uuid.v4(),
        profileId: profileId,
        entityType: 'source',
        entityId: copy.id,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }
}

String _sourceNameKey(String name) => name.trim().toLowerCase();
