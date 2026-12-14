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
/// (ADR-007). The profile's setting change is
/// queued like any profile edit. When this device holds the household list
/// it makes the merge or copy itself and queues the rows, so the switch
/// works offline and the server does not repeat it; otherwise the server
/// makes it, and the next sync brings the result.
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
    final ownNames = {for (final source in own) _nameKey(source.name)};
    final householdNames = {
      for (final source in household) _nameKey(source.name),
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

  /// Joins [profile] to the household list. Returns whether the server
  /// makes the merge, so the caller syncs to bring it.
  Future<bool> join(AppProfile profile) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    // With no other profile using it the server starts the list from this
    // profile's own, replacing any copy here.
    final mergeHere =
        await holdsHouseholdList() && (await status(profile)).householdInUse;
    await database.transaction(() async {
      if (mergeHere) await _mergeIntoHousehold(profile.id, now);
      await bootstrapService.saveServerHouseholdSources(
        profile,
        use: true,
        listsSent: mergeHere,
        at: now,
      );
    });
    return !mergeHere;
  }

  /// Leaves the household list: [leave] is `restore` or `copy`. Returns
  /// whether the server makes the copy, so the caller syncs to bring it.
  Future<bool> leave(AppProfile profile, String leave) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final copyHere = leave == 'copy' && await holdsHouseholdList();
    await database.transaction(() async {
      if (copyHere) await _copyHouseholdToOwn(profile.id, now);
      await bootstrapService.saveServerHouseholdSources(
        profile,
        use: false,
        leave: leave,
        listsSent: copyHere,
        at: now,
      );
    });
    return leave == 'copy' && !copyHere;
  }

  // Each of the profile's sources whose name the household list lacks is
  // added, as the server merges (server/services/householdSources.ts).
  Future<void> _mergeIntoHousehold(String profileId, int now) async {
    final household = {
      for (final source in await database.getSources(
        profileId: householdSourceScopeId,
      ))
        _nameKey(source.name): source.id,
    };
    final linkTo = <String, String>{};
    final added = <LocalSource>[];
    for (final source in await database.getSources(profileId: profileId)) {
      final existing = household[_nameKey(source.name)];
      if (existing != null) {
        linkTo[source.id] = existing;
      } else {
        added.add(source);
      }
    }
    await _queueCopies(householdSourceScopeId, added, linkTo, now);
  }

  // The profile's own list is replaced with a copy of the household's.
  Future<void> _copyHouseholdToOwn(String profileId, int now) async {
    for (final source in await database.getSources(profileId: profileId)) {
      await database.deleteEntity(table: 'sources', id: source.id);
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: profileId,
          entityType: 'source',
          entityId: source.id,
          action: 'delete',
          payloadJson: jsonEncode({
            'id': source.id,
            'profileId': profileId,
            'updatedAt': now,
          }),
          createdAt: now,
        ),
      );
    }
    await _queueCopies(
      profileId,
      await database.getSources(profileId: householdSourceScopeId),
      const {},
      now,
    );
  }

  // Copies [rows] into [scopeId] under new ids, since a source's id is
  // unique across lists, and queues their creates there. A link to a copied
  // row follows it to its copy, one in [linkTo] goes where it says, and any
  // other is dropped. A row is queued after the rows it links to, so the
  // server has them when it checks the link.
  Future<void> _queueCopies(
    String scopeId,
    List<LocalSource> rows,
    Map<String, String> linkTo,
    int now,
  ) async {
    final ids = {...linkTo, for (final row in rows) row.id: _uuid.v4()};
    String? link(String? id) => id == null ? null : ids[id];
    final waiting = [...rows];
    final copied = <String>{};
    while (waiting.isNotEmpty) {
      bool ready(LocalSource row) =>
          [row.aliasForSourceId, row.providedBySourceId].every(
            (id) =>
                id == null ||
                !rows.any((r) => r.id == id) ||
                copied.contains(id),
          );
      // A loop of links would never be ready; it goes as it is.
      final next = waiting.firstWhere(ready, orElse: () => waiting.first);
      waiting.remove(next);
      copied.add(next.id);
      final copy = LocalSource(
        id: ids[next.id]!,
        profileId: scopeId,
        name: next.name,
        type: next.type,
        isActive: next.isActive,
        networkName: next.networkName,
        aliasForSourceId: link(next.aliasForSourceId),
        providedBySourceId: link(next.aliasForSourceId) != null
            ? null
            : link(next.providedBySourceId),
        suspendedAt: next.suspendedAt,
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
          operationId: _uuid.v4(),
          profileId: scopeId,
          entityType: 'source',
          entityId: copy.id,
          action: 'create',
          payloadJson: jsonEncode(payload),
          createdAt: now,
        ),
      );
    }
  }

  static String _nameKey(String name) => name.trim().toLowerCase();
}
