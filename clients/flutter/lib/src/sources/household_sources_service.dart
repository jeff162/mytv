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
      profileId: householdSourceScopeId,
    );
    final ownNames = {for (final source in own) _sourceNameKey(source.name)};
    final householdNames = {
      for (final source in household) _sourceNameKey(source.name),
    };
    final others = await SessionBootstrapService.knownServerProfiles(database);
    return HouseholdSourcesStatus(
      householdJoinedAt: profile.householdJoinedAt,
      ownSourceCount: own.length,
      ownOnlyCount: ownNames.difference(householdNames).length,
      householdOnlyCount: householdNames.difference(ownNames).length,
      householdInUse: others.any(
        (other) => other.id != profile.id && other.useHouseholdSources,
      ),
    );
  }

  /// Joins [profile] to the household list. Returns whether the caller
  /// syncs to bring the list: the server starts it from this profile's
  /// own when no other profile uses it, and a device that does not hold it
  /// has nothing to show yet.
  Future<bool> join(AppProfile profile) async {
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
    final mergeHere = leave == 'copy' && await holdsHouseholdList();
    await database.transaction(() async {
      if (mergeHere) {
        await addHouseholdSourcesToOwn(
          database,
          profile.id,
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
}

/// Adds the household's sources to [profileId]'s own list held here, as the
/// server merges on a leave (server/services/householdSources.ts), and
/// queues the changes: over the source of the same name there, which takes
/// the household's version as an edit of it, or as a copy under a new id.
/// Links follow a source to its place in the own list, and each change is
/// queued after those of the sources it links to
/// ([SourceHelper.linkedFirst]). For a leave, and for a profile taken
/// local, which stops using the household list.
Future<void> addHouseholdSourcesToOwn(
  LocalDatabase database,
  String profileId, {
  required int at,
  Uuid uuid = const Uuid(),
}) async {
  final now = at;
  final own = {
    for (final source in await database.getSources(profileId: profileId))
      _sourceNameKey(source.name): source,
  };
  final household = SourceHelper.linkedFirst(
    await database.getSources(profileId: householdSourceScopeId),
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
