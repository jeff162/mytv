// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../recommendations/recommender_rows.dart';
import '../shows/episode_marks.dart';
import '../shows/title_identity.dart';
import 'profile_upload_queue.dart';
import 'sync_client.dart';
import 'sync_collisions.dart';
import 'sync_types.dart';

class LocalSyncService {
  LocalSyncService({
    required this.database,
    required this.syncClient,
    required this.profileId,
    required this.cursor,
    this.batchSize = 200,
    this.syncSources = true,
    this.profileGeneration,
    this.householdSourcesGeneration,
    this.onChangesRefused,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final SyncClient syncClient;
  final String profileId;

  /// How far into the profile's sync log this device has applied changes,
  /// sent with every push so the server knows what the changes were made
  /// knowing. The caller moves it on after each pull it applies.
  int cursor;
  final int batchSize;

  /// Whether this device sends and receives the profile's sources. Off
  /// while it has opted out of household sources, and while a household
  /// sources reset waits for the user's answer.
  final bool syncSources;

  /// The sync generations this device last synced against, sent with each
  /// push; see [SyncGenerations]. Null leaves that scope unchecked.
  final int? profileGeneration;
  final int? householdSourcesGeneration;

  /// Told, in words for the user, about changes the server refused and this
  /// device dropped (a stale progress edit losing to a farther position,
  /// say), so none disappears unseen.
  final void Function(String detail)? onChangesRefused;
  final Uuid _uuid;

  static const sourceEntityTypes = {'source', 'sources'};

  /// Sends every queued change, [batchSize] at a time, leaving out those
  /// held for the user. Changes the server refused as collisions stay
  /// queued, and [PushResult.conflicted] says to pull, compare and send
  /// again; nothing more is sent until then.
  Future<PushResult> pushQueuedOperations() async {
    var applied = 0;
    while (true) {
      final batch = await _pushBatch();
      applied += batch.applied;
      // Every change in a batch leaves the queue unless it collided, so
      // each pass sends new ones and the loop ends.
      if (batch.conflicted || !batch.full) {
        return PushResult(applied: applied, conflicted: batch.conflicted);
      }
    }
  }

  Future<({int applied, bool conflicted, bool full})> _pushBatch() async {
    final syncableQueued = await _syncableQueue(limit: batchSize);
    if (syncableQueued.isEmpty) {
      return (applied: 0, conflicted: false, full: false);
    }

    final pushResponse = await syncClient.pushOperations(
      operations: syncableQueued.map(_toSyncOperation).toList(),
      cursor: cursor,
      profileGeneration: profileGeneration,
      householdSourcesGeneration: syncSources
          ? householdSourcesGeneration
          : null,
    );
    final pushedSourceOperations = syncableQueued.any(
      (item) => _isSourceEntity(item.entityType.toLowerCase()),
    );

    // The server keeps nothing from a push made before its purge point.
    // The changes stay queued until the user picks between them and the
    // server's copy.
    if (pushResponse.snapshotRequired) {
      throw const SyncResetPending(SyncResetKind.deviceAway);
    }

    final settled = await _settleSentOperations(syncableQueued, pushResponse);
    if (pushResponse.profileResetRequired) {
      throw const SyncResetPending(SyncResetKind.profileRestored);
    }
    if (settled.householdSourcesRefused) {
      throw const SyncResetPending(SyncResetKind.householdSourcesRestored);
    }

    if (pushResponse.needsReconcilePull) {
      final pullResult = await pullAndApply(since: cursor);
      cursor = pullResult.cursor;
      if (settled.rejected.isNotEmpty) {
        await seedFromServerSnapshot(authoritative: true);
      } else if (pushedSourceOperations && pullResult.appliedCount == 0) {
        await _reconcileCanonicalSources();
      }
    }

    return (
      applied: settled.applied,
      conflicted: pushResponse.conflicts.isNotEmpty,
      full: syncableQueued.length == batchSize,
    );
  }

  /// Compares the profile's queued changes with [snapshot], the server's
  /// current rows (see `sync_collisions.dart`): a change that collides with
  /// one made elsewhere is held for the user, one the server already has is
  /// dropped, and a held change whose collision has gone is released.
  /// Returns how many changes are held afterwards.
  Future<int> holdCollisions(ProfileSnapshot snapshot) async {
    final queued = await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
      excludeEntityTypes: syncSources ? const {} : sourceEntityTypes,
    );
    if (queued.isEmpty) return 0;
    final rows = <String, Map<String, Map<String, Object?>>>{
      'shows': _byId(snapshot.shows),
      'sources': _byId(snapshot.sources),
      'recommendations': _byId(snapshot.recommendations),
      'contacts': _byId(snapshot.contacts),
    };
    final created = <String>{};
    final alreadyOnServer = <String>[];
    // A row's held changes are decided together, and a later change to it
    // may build on a held one (an edit made here after it), so once a row
    // has a held change the rest of its changes wait with it.
    final heldRowCollisions = <String, SyncCollision>{};
    var held = 0;
    for (final item in queued) {
      final table = _tableForEntityType(item.entityType.toLowerCase());
      final id = item.entityId;
      if (table == null || id == null) continue;
      final key = '$table:$id';
      final heldRow = heldRowCollisions[key];
      final check = heldRow != null
          ? HoldForUser(heldRow)
          : checkQueuedChange(
              item,
              remote: rows[table]?[id],
              createdHere: created.contains(key),
            );
      if (item.action.toLowerCase() == 'create') created.add(key);
      switch (check) {
        case HoldForUser(
              collision: SyncCollision(
                kind: SyncCollisionKind.deletedElsewhere,
              ),
            )
            when await database.getEntityRow(table: table, id: id) == null:
          // Deleted here as well, so both sides agree.
          alreadyOnServer.add(item.operationId);
        case HoldForUser(:final collision):
          await database.holdQueuedOperation(
            item.operationId,
            collisionJson: collision.toJsonText(),
          );
          heldRowCollisions[key] = collision;
          held++;
        case SendAsIs():
          if (item.isHeld) {
            await database.releaseQueuedOperation(item.operationId);
          }
          _advanceSource(rows, table, id, item.payloadJson);
        case AlreadyOnServer():
          alreadyOnServer.add(item.operationId);
        case SendTrimmed(:final payload):
          await database.releaseQueuedOperation(
            item.operationId,
            payloadJson: jsonEncode(payload),
          );
          _advanceSource(rows, table, id, jsonEncode(payload));
      }
    }
    await database.markOperationsApplied(alreadyOnServer);
    await database.purgeAppliedOperations(profileId: profileId);
    return held;
  }

  Map<String, Map<String, Object?>> _byId(List<Map<String, Object?>> rows) => {
    for (final row in rows) ?_asString(row['id']): row,
  };

  /// After a source update will be sent, later changes to the same source
  /// are compared with the row as it will be (see [sourceRowAfter]).
  void _advanceSource(
    Map<String, Map<String, Map<String, Object?>>> rows,
    String table,
    String id,
    String? payloadJson,
  ) {
    if (table != 'sources') return;
    final remote = rows[table]?[id];
    final payload = _decodePayload(payloadJson);
    if (remote == null || payload == null) return;
    rows[table]![id] = sourceRowAfter(remote, payload);
  }

  /// The rows with changes held for the user, in queue order.
  Future<List<HeldRow>> heldRows() async {
    final heldByRow = <(String, String), List<LocalSyncQueueItem>>{};
    for (final item in await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
    )) {
      final id = item.entityId;
      if (!item.isHeld || id == null) continue;
      heldByRow
          .putIfAbsent((_entityTypeName(item.entityType), id), () => [])
          .add(item);
    }
    return [
      for (final MapEntry(key: (entityType, id), value: held)
          in heldByRow.entries)
        ?await _heldRow(entityType, id, held),
    ];
  }

  Future<HeldRow?> _heldRow(
    String entityType,
    String id,
    List<LocalSyncQueueItem> held,
  ) async {
    final table = _tableForEntityType(entityType);
    if (table == null) return null;
    final row = await database.getEntityRow(table: table, id: id);
    final remote = SyncCollision.fromJsonText(held.last.collisionJson)?.remote;
    // Every group the held changes touch, colliding or not: keeping this
    // device's version sends all of them.
    final groups = <String>{
      for (final item in held)
        if (_decodePayload(item.payloadJson)?['baseVersions']
            case final Map<Object?, Object?> base)
          for (final group in base.keys)
            if (group is String) group,
    };
    final kind = row == null
        ? SyncCollisionKind.editedElsewhere
        : remote == null
        ? SyncCollisionKind.deletedElsewhere
        : SyncCollisionKind.changedElsewhere;
    return HeldRow(
      entityType: entityType,
      entityId: id,
      kind: kind,
      groups: groups.toList(),
      local: row == null
          ? null
          : ({...?_decodePayload(row['rawJson'] as String?), ...row}
              ..remove('rawJson')),
      remote: remote,
    );
  }

  /// "Keep this" for [row]: its held changes are replaced with one
  /// the server will now accept (see `sync_collisions.dart`), sent on the
  /// next sync. Does nothing when nothing is held for it any more (a sync
  /// released it while the user was deciding).
  Future<void> keepThisDevicesVersion(HeldRow row) async {
    final held = await _heldFor(row);
    final table = _tableForEntityType(row.entityType);
    if (held.isEmpty || table == null) return;
    final local = await database.getEntityRow(table: table, id: row.entityId);
    final remote = SyncCollision.fromJsonText(held.last.collisionJson)?.remote;
    final now = DateTime.now().millisecondsSinceEpoch;

    final String action;
    final Map<String, Object?> payload;
    final int at;
    if (local == null) {
      // Deleted here: the delete again, newer than the edit elsewhere (the
      // server refuses a delete older than the row's last change). The
      // clock can step back, so never at or before that edit.
      action = 'delete';
      at = max(now, (_asInt(remote?['updatedAt']) ?? 0) + 1);
      payload = {'id': row.entityId, 'profileId': profileId, 'updatedAt': at};
    } else if (remote == null) {
      // Deleted elsewhere: the whole row created again, newer than the
      // delete (the server refuses a create older than the tombstone).
      action = 'create';
      at = now;
      payload = {...?createPayloadForRow(table, local), 'updatedAt': at};
    } else {
      action = 'update';
      at = now;
      payload = keptSourceUpdate(
        local: local,
        remote: remote,
        groups: row.groups,
        at: at,
      );
    }
    await database.replaceQueuedOperations(
      [for (final item in held) item.operationId],
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: profileId,
        entityType: row.entityType,
        entityId: row.entityId,
        action: action,
        payloadJson: jsonEncode(payload),
        createdAt: at,
      ),
    );
    if (action == 'create' && table == 'shows') {
      await EpisodeMarks(
        database: database,
        uuid: _uuid,
      ).requeueForShow(profileId: profileId, showId: row.entityId, at: at + 1);
    }
    if (action == 'create' && recommenderParentKinds.contains(row.entityType)) {
      await RecommenderRows(database: database, uuid: _uuid).requeueForParent(
        profileId: profileId,
        parentKind: row.entityType,
        parentId: row.entityId,
        at: at + 1,
      );
    }
  }

  /// "Use server's version" for [row]: its held changes are dropped and the
  /// server's version goes on this device. Does nothing when nothing is
  /// held for it any more.
  Future<void> useOtherVersion(HeldRow row) async {
    final held = await _heldFor(row);
    final table = _tableForEntityType(row.entityType);
    if (held.isEmpty || table == null) return;
    final remote = SyncCollision.fromJsonText(held.last.collisionJson)?.remote;
    if (remote == null) {
      // The row goes before its changes: should the app stop between the
      // two, the next comparison drops changes to a row gone on both sides,
      // where a row left without its changes would never sync again.
      await database.deleteEntity(table: table, id: row.entityId);
      await database.deleteQueuedOperationsForEntity(
        profileId: profileId,
        entityType: row.entityType,
        entityId: row.entityId,
      );
      return;
    }
    await database.markOperationsApplied([
      for (final item in held) item.operationId,
    ]);
    await database.purgeAppliedOperations(profileId: profileId);
    // A change of this device's that did not collide keeps its row until it
    // is sent, as in the snapshot pass; the pass after it brings the rest.
    if (await database.hasPendingOperationForEntity(
      profileId: profileId,
      entityType: row.entityType,
      entityId: row.entityId,
    )) {
      return;
    }
    final updatedAt = _rowTimestamp(remote);
    switch (table) {
      case 'shows':
        await _applyShow(row.entityId, remote, updatedAt, authoritative: true);
      case 'sources':
        await _applySource(
          row.entityId,
          remote,
          updatedAt,
          authoritative: true,
        );
      case 'recommendations':
        await _applyRecommendation(
          row.entityId,
          remote,
          updatedAt,
          authoritative: true,
          takeTmdbData: true,
        );
      case 'contacts':
        await _applyContact(
          row.entityId,
          remote,
          updatedAt,
          authoritative: true,
        );
    }
  }

  /// `entityType:id` of each row with a held change.
  Future<Set<String>> _heldRowKeys() async => {
    for (final item in await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
    ))
      if (item.isHeld && item.entityId != null)
        '${_entityTypeName(item.entityType)}:${item.entityId}',
  };

  Future<List<LocalSyncQueueItem>> _heldFor(HeldRow row) async => [
    for (final item in await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
    ))
      if (item.isHeld &&
          item.entityId == row.entityId &&
          _entityTypeName(item.entityType) == row.entityType)
        item,
  ];

  /// The singular entity type (`show`), as Flutter queues it, for one that
  /// may be plural.
  String _entityTypeName(String entityType) {
    final lower = entityType.toLowerCase();
    return lower.endsWith('s') ? lower.substring(0, lower.length - 1) : lower;
  }

  /// Adds this profile to the server in one step, with [profile] (its id,
  /// name and origin) and everything queued for it, which is
  /// then settled as a push's changes are. The caller records the profile
  /// as on the server, then reports a household sources reset if
  /// `householdSourcesRefused`: the profile is on the server either way.
  Future<({AddProfileResponse response, bool householdSourcesRefused})>
  addProfileToServer(Map<String, Object?> profile) async {
    final queued = await _syncableQueue(limit: null);
    final response = await syncClient.addProfile(
      profile: profile,
      operations: queued.map(_toSyncOperation).toList(),
      householdSourcesGeneration: syncSources
          ? householdSourcesGeneration
          : null,
    );
    final settled = await _settleSentOperations(queued, response.push);
    return (
      response: response,
      householdSourcesRefused: settled.householdSourcesRefused,
    );
  }

  /// Stores [snapshot] as this device's copy of a profile it is joining,
  /// with [settings] (its cursor and generations), in one transaction.
  /// The profile has nothing on this device yet, so every row is taken
  /// as the server has it.
  Future<void> storeJoinedSnapshot(
    ProfileSnapshot snapshot, {
    required Map<String, String> settings,
  }) {
    Iterable<(String, Map<String, Object?>)> withIds(
      List<Map<String, Object?>> rows,
    ) sync* {
      for (final row in rows) {
        final id = _asString(row['id']);
        if (id != null && id.isNotEmpty) yield (id, row);
      }
    }

    return database.storeJoinedProfile(
      shows: [
        for (final (id, row) in withIds(snapshot.shows))
          _showFromPayload(
            id,
            _normalizeShowPayload(row),
            _rowTimestamp(row),
            null,
          ),
      ],
      // A device not syncing sources keeps its own list.
      sources: syncSources
          ? [
              for (final (id, row) in withIds(snapshot.sources))
                _localSourceFromRow(id, row, _rowTimestamp(row), null),
            ]
          : const [],
      recommendations: [
        for (final (id, row) in withIds(snapshot.recommendations))
          _recommendationFromPayload(id, row, _rowTimestamp(row), null),
      ],
      contacts: [
        for (final (id, row) in withIds(snapshot.contacts))
          _contactFromPayload(id, row, _rowTimestamp(row), null),
      ],
      received: [for (final row in snapshot.received) ?_receivedFromRow(row)],
      sent: [for (final row in snapshot.sent) ?_sentFromRow(row)],
      recommenders: [
        for (final row in snapshot.recommenders) ?_recommenderFromRow(row),
      ],
      episodeMarks: [
        for (final row in snapshot.episodeMarks)
          ?LocalEpisodeMark.read(row, profileId: profileId),
      ],
      settings: settings,
    );
  }

  /// The queued changes to send: not those held for the user, nor sources
  /// while this device is not syncing them.
  Future<List<LocalSyncQueueItem>> _syncableQueue({required int? limit}) {
    return database.getQueuedOperations(
      profileId: profileId,
      limit: limit,
      excludeEntityTypes: syncSources ? const {} : sourceEntityTypes,
      excludeHeld: true,
    );
  }

  /// Settles [sent] after the server answered with [response]: changes it
  /// rejected are dropped into the rejected-changes report, changes it
  /// refused for a reset or as collisions stay queued for the user's
  /// choice, and the rest leave the queue.
  Future<({int applied, Set<String> rejected, bool householdSourcesRefused})>
  _settleSentOperations(
    List<LocalSyncQueueItem> sent,
    SyncPushResponse response,
  ) async {
    final resetRefused = <String>{
      for (final item in sent)
        if (_refusedForReset(item, response)) item.operationId,
    };
    final conflicted = response.conflictOperationIds;
    final rejected = response.errorOperationIds
        .difference(resetRefused)
        .difference(conflicted);
    // A mark goes with its show and a recommender with its parent, whose own
    // delete or collision says what happened, so one refused for that is not
    // a change to report.
    final lostWithShow = <String>{
      for (final error in response.errors)
        if (error.error == "stale episode mark after its show's delete" ||
            error.error == "stale recommender create after its parent's delete")
          ?error.operationId,
    };
    await database.markOperationsApplied(
      rejected.intersection(lostWithShow).toList(),
    );
    final reported = rejected.difference(lostWithShow);
    if (reported.isNotEmpty) {
      await _discardRejectedQueuedOperations(
        sent.where((item) => reported.contains(item.operationId)).toList(),
        kind: 'serverRejectedPushOperations',
        reason: response.errorSummary,
        tellUser: true,
      );
    }

    final appliedIds = sent
        .map((item) => item.operationId)
        .where(
          (operationId) =>
              !rejected.contains(operationId) &&
              !resetRefused.contains(operationId) &&
              !conflicted.contains(operationId),
        )
        .toList();
    await database.markOperationsApplied(appliedIds);
    await database.purgeAppliedOperations(profileId: profileId);
    await _reportLostFields(sent, response.partial);
    return (
      applied: appliedIds.length,
      rejected: rejected,
      householdSourcesRefused:
          response.householdSourcesResetRequired && resetRefused.isNotEmpty,
    );
  }

  /// Drops the profile's queued changes ([entityTypes] only, when given)
  /// after the user chose the server's copy over them, recording them in
  /// the rejected-changes report as a refused push is. Returns how many.
  Future<int> discardQueuedOperations({
    Set<String>? entityTypes,
    required String kind,
    required String reason,
  }) async {
    final queued = await database.getQueuedOperations(
      profileId: profileId,
      limit: null,
      entityTypes: entityTypes,
    );
    await _discardRejectedQueuedOperations(queued, kind: kind, reason: reason);
    return queued.length;
  }

  /// [tellUser] passes the description to [onChangesRefused]: for changes
  /// the server refused, not ones the user chose to drop.
  Future<void> _discardRejectedQueuedOperations(
    List<LocalSyncQueueItem> queued, {
    required String kind,
    required String reason,
    bool tellUser = false,
  }) async {
    if (queued.isEmpty) return;
    final operationIds = queued.map((item) => item.operationId).toList();
    await database.markOperationsApplied(operationIds);
    await database.purgeAppliedOperations(profileId: profileId);
    await database.setSetting(
      key: 'sync.lastRejectedOperations.$profileId.kind',
      value: kind,
    );
    await database.setSetting(
      key: 'sync.lastRejectedOperations.$profileId.count',
      value: operationIds.length.toString(),
    );
    await database.setSetting(
      key: 'sync.lastRejectedOperations.$profileId.reason',
      value: reason,
    );
    final detail = await _describeRejectedOperations(queued, reason);
    if (detail != null) {
      await database.setSetting(
        key: 'sync.lastRejectedOperations.$profileId.detail',
        value: detail,
      );
      if (tellUser) onChangesRefused?.call(detail);
    }
    await database.setSetting(
      key: 'sync.lastRejectedOperations.$profileId.at',
      value: DateTime.now().millisecondsSinceEpoch.toString(),
    );
  }

  Future<String?> _describeRejectedOperations(
    List<LocalSyncQueueItem> queued,
    String reason,
  ) async {
    if (queued.isEmpty) return null;
    if (queued.length > 1) {
      return '${queued.length} local updates were skipped because the server had newer data. The device now reflects the server copy.';
    }

    final item = queued.single;
    Map<String, Object?>? payload;
    try {
      payload = _decodePayload(item.payloadJson);
    } catch (_) {
      payload = null;
    }
    // An update carries only the fields it changed, so the title usually
    // comes from this device's row.
    final title =
        (payload == null ? null : _stringValue(payload['title'])) ??
        await _storedTitle(item);
    final entityLabel = title == null || title.isEmpty
        ? item.entityType.toLowerCase()
        : '"$title"';

    if (item.entityType.toLowerCase() == 'show' &&
        reason == 'stale show progress version') {
      final progressLabel = _progressLabel(payload);
      return 'Local watched progress for $entityLabel${progressLabel == null ? '' : ' ($progressLabel)'} was skipped because the server already had newer watch progress. The device now reflects the server copy.';
    }

    if (item.entityType.toLowerCase() == 'show' &&
        reason == 'stale show watch later') {
      return '$entityLabel stays in Watching, because an episode was marked watched on another device.';
    }

    if (item.entityType.toLowerCase() == 'show' &&
        reason == 'stale show update after delete') {
      return 'A local change for $entityLabel was skipped because that show was already removed on the server. The device now reflects the server copy.';
    }

    if (item.entityType.toLowerCase() == _markEntityType) {
      final showId = _stringValue(payload?['showId']);
      final show = showId == null
          ? null
          : await database.getEntityRow(table: 'shows', id: showId);
      return 'A change to an episode of "${_stringValue(show?['title']) ?? 'a show'}" was replaced by a newer one made elsewhere.';
    }

    return 'A local ${item.entityType.toLowerCase()} ${item.action} was skipped because the server had newer data. The device now reflects the server copy.';
  }

  /// Tells the user about fields of applied updates that lost to a newer
  /// edit made elsewhere. Only toasted, not written to the rejected-changes
  /// report, which keeps one entry and would lose a refusal to this.
  Future<void> _reportLostFields(
    List<LocalSyncQueueItem> sent,
    List<SyncPushPartial> partial,
  ) async {
    final byId = {for (final item in sent) item.operationId: item};
    final lost = <(LocalSyncQueueItem, List<String>)>[];
    for (final entry in partial) {
      final item = byId[entry.operationId];
      if (item == null) continue;
      final labels = _lostFieldLabels[item.entityType.toLowerCase()] ?? {};
      final named = [for (final field in entry.fields) ?labels[field]];
      if (named.isNotEmpty) lost.add((item, named));
    }
    if (lost.isEmpty) return;
    if (lost.length > 1) {
      onChangesRefused?.call(
        'Parts of ${lost.length} local edits were replaced by newer edits made elsewhere. The device now reflects the server copy.',
      );
      return;
    }
    final (item, named) = lost.single;
    final title = await _storedTitle(item);
    final subject = title == null || title.isEmpty
        ? 'this ${item.entityType.toLowerCase()}'
        : '"$title"';
    onChangesRefused?.call(
      'Your change to the ${_joinLabels(named)} for $subject was replaced by a newer edit made elsewhere.',
    );
  }

  /// The fields a user edits by hand, as a toast names them. Others (TMDB
  /// data, times the app stamps itself) are left out of the toast.
  static const _lostFieldLabels = <String, Map<String, String>>{
    'show': {
      'title': 'title',
      'service': 'service',
      'status': 'status',
      'isArchived': 'archive state',
      'rating': 'rating',
      'suggestToOthers': '"Suggest to others" setting',
      'comments': 'comments',
    },
    'recommendation': {
      'title': 'title',
      'notes': 'notes',
      'service': 'service',
    },
    'contact': {'name': 'name'},
    'profile': {'name': 'name', 'initials': 'initials', 'color': 'color'},
  };

  static String _joinLabels(List<String> labels) {
    if (labels.length == 1) return labels.single;
    return '${labels.sublist(0, labels.length - 1).join(', ')} and ${labels.last}';
  }

  Future<String?> _storedTitle(LocalSyncQueueItem item) async {
    final table = _tableForEntityType(item.entityType.toLowerCase());
    final id = item.entityId;
    if (table == null || id == null) return null;
    final row = await database.getEntityRow(table: table, id: id);
    return _stringValue(row?['title']) ?? _stringValue(row?['name']);
  }

  String? _progressLabel(Map<String, Object?>? payload) {
    if (payload == null) return null;
    final season = _asInt(payload['currentSeason']);
    final episode = _asInt(payload['currentEpisode']);
    if (season == null || episode == null) return null;
    return 'S$season E$episode';
  }

  String? _stringValue(Object? value) {
    if (value is String) return value.trim();
    return null;
  }

  /// Pulls and applies the server's changes after [since]. When the
  /// server says this device missed changes it no longer holds and
  /// [applyAfterGap] is false, nothing is applied, so the user can still
  /// choose between this device's copy and the server's.
  Future<PullApplyResult> pullAndApply({
    int since = 0,
    bool applyAfterGap = true,
  }) async {
    var cursor = since;
    var latestSequence = since;
    var totalApplied = 0;
    var snapshotRequired = false;

    while (true) {
      final response = await syncClient.pullOperations(
        since: cursor,
        limit: batchSize,
      );
      cursor = response.cursor;
      latestSequence = response.latestSequence;
      snapshotRequired = snapshotRequired || response.snapshotRequired;
      if (snapshotRequired && !applyAfterGap) {
        return PullApplyResult(
          cursor: since,
          latestSequence: latestSequence,
          appliedCount: 0,
          snapshotRequired: true,
        );
      }

      for (final operation in response.operations) {
        if (operation.profileId != profileId) continue;
        final applied = await _applyPulledOperation(operation);
        if (applied) totalApplied++;
      }

      if (!response.hasMore) {
        return PullApplyResult(
          cursor: cursor,
          latestSequence: latestSequence,
          appliedCount: totalApplied,
          snapshotRequired: snapshotRequired,
        );
      }
    }
  }

  /// Replaces this device's copy of the profile's sources with the
  /// server's, after a household sources reset the user accepted.
  Future<void> reloadSourcesFromServer() async {
    await _seedSources(await syncClient.fetchSources(), authoritative: true);
  }

  /// Applies the server's [rows] as the profile's sources, leaving those
  /// with a change in [held] alone. [authoritative] also removes local
  /// sources the server does not have, except those with a change still
  /// queued. Returns how many were applied and removed.
  Future<(int, int)> _seedSources(
    List<Map<String, Object?>> rows, {
    required bool authoritative,
    Set<String> held = const {},
  }) async {
    var seeded = 0;
    final sourceIds = <String>{};
    for (final row in rows) {
      final id = _asString(row['id']);
      if (id == null || id.isEmpty) continue;
      sourceIds.add(id);
      if (held.contains('source:$id')) continue;
      final hasPendingLocalChange = await database.hasPendingOperationForEntity(
        profileId: profileId,
        entityType: 'source',
        entityId: id,
      );
      await _applySource(
        id,
        row,
        _rowTimestamp(row),
        authoritative: authoritative && !hasPendingLocalChange,
      );
      seeded++;
    }
    final pruned = authoritative
        ? await database.deleteEntitiesNotIn(
            table: 'sources',
            profileId: profileId,
            retainedIds: sourceIds,
          )
        : 0;
    return (seeded, pruned);
  }

  Future<void> acknowledgePulledCursor({required int cursor}) async {
    await syncClient.updateCursor(cursor: cursor);
  }

  /// Brings this device's copy in line with [snapshot], the server's
  /// current rows (read now when not given). Rows with a change still
  /// queued here keep this device's version.
  Future<ProfileSnapshotSeedResult> seedFromServerSnapshot({
    bool authoritative = false,
    ProfileSnapshot? snapshot,
  }) async {
    final rows = snapshot ?? await syncClient.fetchSnapshot();
    // A row with a held change keeps this device's version, whatever the
    // server's: it is half of what the user is asked to choose between,
    // and keeping it sends it. That includes a row this device deleted,
    // which would otherwise come back.
    final held = await _heldRowKeys();
    final shows = rows.shows;
    final sources = syncSources ? rows.sources : const <Map<String, Object?>>[];
    final recommendations = rows.recommendations;
    final contacts = rows.contacts;
    final received = rows.received;

    var seededShows = 0;
    final showIds = <String>{};
    for (final row in shows) {
      final id = _asString(row['id']);
      if (id == null || id.isEmpty) continue;
      showIds.add(id);
      if (held.contains('show:$id')) continue;
      final hasPendingLocalChange = await database.hasPendingOperationForEntity(
        profileId: profileId,
        entityType: 'show',
        entityId: id,
      );
      await _applyShow(
        id,
        row,
        _rowTimestamp(row),
        authoritative: !hasPendingLocalChange,
      );
      seededShows++;
    }
    final prunedShows = authoritative
        ? await database.deleteEntitiesNotIn(
            table: 'shows',
            profileId: profileId,
            retainedIds: showIds,
          )
        : 0;

    // A device not syncing sources keeps its own list.
    final (seededSources, prunedSources) = syncSources
        ? await _seedSources(sources, authoritative: authoritative, held: held)
        : (0, 0);

    var seededRecommendations = 0;
    final recommendationIds = <String>{};
    for (final row in recommendations) {
      final id = _asString(row['id']);
      if (id == null || id.isEmpty) continue;
      recommendationIds.add(id);
      if (held.contains('recommendation:$id')) continue;
      final hasPendingLocalChange = await database.hasPendingOperationForEntity(
        profileId: profileId,
        entityType: 'recommendation',
        entityId: id,
      );
      await _applyRecommendation(
        id,
        row,
        _rowTimestamp(row),
        authoritative: authoritative && !hasPendingLocalChange,
        // TMDB details are refreshable cache data, so the server's copy
        // replaces the device's, as for shows.
        takeTmdbData: !hasPendingLocalChange,
      );
      seededRecommendations++;
    }
    final prunedRecommendations = authoritative
        ? await database.deleteEntitiesNotIn(
            table: 'recommendations',
            profileId: profileId,
            retainedIds: recommendationIds,
          )
        : 0;

    var seededContacts = 0;
    final contactIds = <String>{};
    for (final row in contacts) {
      final id = _asString(row['id']);
      if (id == null || id.isEmpty) continue;
      contactIds.add(id);
      if (held.contains('contact:$id')) continue;
      final hasPendingLocalChange = await database.hasPendingOperationForEntity(
        profileId: profileId,
        entityType: 'contact',
        entityId: id,
      );
      await _applyContact(
        id,
        row,
        _rowTimestamp(row),
        authoritative: authoritative && !hasPendingLocalChange,
      );
      seededContacts++;
    }
    final prunedContacts = authoritative
        ? await database.deleteEntitiesNotIn(
            table: 'contacts',
            profileId: profileId,
            retainedIds: contactIds,
          )
        : 0;

    // Receipts and sent rows are only ever added, so even an authoritative
    // pass keeps local ones the server does not list yet.
    for (final row in received) {
      await _applyReceived(row);
    }
    for (final row in rows.sent) {
      await _applySent(row);
    }

    // Recommender rows the server has are added. An authoritative pass also
    // removes the ones it does not, as for the rows they belong to, except
    // those with a change still queued and those whose parent the server
    // lacks too: it lost them with the parent, which is still here because it
    // has a change queued or held, and keeping it brings them back.
    final recommenderIds = <String>{};
    for (final row in rows.recommenders) {
      final recommender = _recommenderFromRow(row);
      if (recommender == null) continue;
      recommenderIds.add(recommender.id);
      await _applyRecommender(recommender);
    }
    if (authoritative) {
      for (final row in await database.getRecommenders(profileId: profileId)) {
        final parentIds = row.parentKind == 'show'
            ? showIds
            : recommendationIds;
        if (!parentIds.contains(row.parentId)) recommenderIds.add(row.id);
      }
      await database.deleteEntitiesNotIn(
        table: 'recommenders',
        profileId: profileId,
        retainedIds: recommenderIds,
      );
    }
    await _seedEpisodeMarks(
      rows.episodeMarks,
      showIds: showIds,
      authoritative: authoritative,
    );

    return ProfileSnapshotSeedResult(
      shows: seededShows,
      sources: seededSources,
      recommendations: seededRecommendations,
      contacts: seededContacts,
      prunedShows: prunedShows,
      prunedSources: prunedSources,
      prunedRecommendations: prunedRecommendations,
      prunedContacts: prunedContacts,
    );
  }

  Future<HouseholdSourceMergeResult> mergeHouseholdSourcesOnOptIn() async {
    final localSources = await database.getSources(profileId: profileId);
    final remoteSources = await _fetchCanonicalSources();
    final remoteByName = {
      for (final source in remoteSources) _sourceNameKey(source.name): source,
    };

    var downloaded = 0;
    var replacedLocal = 0;
    for (final remote in remoteSources) {
      final matchingLocal = _findSourceByName(localSources, remote.name);
      if (matchingLocal != null && matchingLocal.id != remote.id) {
        await database.deleteEntity(table: 'sources', id: matchingLocal.id);
        await database.deleteQueuedOperationsForEntity(
          profileId: profileId,
          entityType: 'source',
          entityId: matchingLocal.id,
        );
        replacedLocal++;
      }
      if (matchingLocal == null) {
        downloaded++;
      }
      await database.upsertSource(_sourceForLocalProfile(remote));
    }

    final localOnlySources = localSources
        .where(
          (source) => !remoteByName.containsKey(_sourceNameKey(source.name)),
        )
        .toList();
    final uploaded = await _pushLocalOnlySources(localOnlySources);

    if (uploaded > 0) {
      final refreshedSources = await _fetchCanonicalSources();
      for (final source in refreshedSources) {
        await database.upsertSource(_sourceForLocalProfile(source));
      }
    }

    return HouseholdSourceMergeResult(
      uploaded: uploaded,
      downloaded: downloaded,
      replacedLocal: replacedLocal,
    );
  }

  Future<bool> _applyPulledOperation(SyncOperation operation) async {
    final entityType = operation.entityType.toLowerCase();
    if (!syncSources && _isSourceEntity(entityType)) return false;

    final action = operation.action.toLowerCase();
    final payload = operation.payload ?? const <String, Object?>{};
    final entityId = operation.entityId ?? _asString(payload['id']);
    if (entityId == null || entityId.isEmpty) return false;

    // A row with a change still queued here keeps this device's version
    // until the change is sent or settled: the comparison before sending
    // decides between the two, and the snapshot pass after it brings the
    // server's row.
    if (await database.hasPendingOperationForEntity(
      profileId: profileId,
      entityType: entityType,
      entityId: entityId,
    )) {
      return false;
    }

    if (entityType == 'recommender') {
      if (action == 'create') {
        final recommender = _recommenderFromRow({...payload, 'id': entityId});
        return recommender != null && await _applyRecommender(recommender);
      }
      if (_isDeleteAction(action)) {
        await database.deleteEntity(table: 'recommenders', id: entityId);
        return true;
      }
      return false;
    }

    if (entityType == _markEntityType) {
      final mark = action == 'create'
          ? LocalEpisodeMark.read(payload, profileId: profileId)
          : null;
      return mark != null && await _applyEpisodeMark(mark);
    }

    if (_isDeleteAction(action)) {
      final table = _tableForEntityType(entityType);
      if (table == null) return false;
      final existing = await database.getEntityRow(table: table, id: entityId);
      if (!_shouldApplyIncomingChange(
        existing: existing,
        incomingUpdatedAt: operation.createdAt,
      )) {
        return false;
      }
      await database.deleteEntity(table: table, id: entityId);
      return true;
    }

    if (entityType == 'show' || entityType == 'shows') {
      await _applyShow(entityId, payload, operation.createdAt);
      return true;
    }
    if (_isSourceEntity(entityType)) {
      await _applySource(entityId, payload, operation.createdAt);
      return true;
    }
    if (entityType == 'recommendation' || entityType == 'recommendations') {
      await _applyRecommendation(entityId, payload, operation.createdAt);
      return true;
    }
    if (entityType == 'contact' || entityType == 'contacts') {
      await _applyContact(entityId, payload, operation.createdAt);
      return true;
    }
    if (entityType == 'received' && action == 'create') {
      return _applyReceived({...payload, 'id': entityId});
    }
    if (entityType == 'sent' && action == 'create') {
      return _applySent({...payload, 'id': entityId});
    }
    // A profile's name and picture are read from the server's profile list,
    // which the load after every sync fetches, so a pulled 'profile' edit
    // needs nothing here.

    return false;
  }

  static const _markEntityType = 'episode_mark';

  /// Stores a mark from the server, unless this device no longer has its show
  /// or has a newer edit of it.
  Future<bool> _applyEpisodeMark(
    LocalEpisodeMark mark, {
    bool force = false,
  }) async {
    final show = await database.getEntityRow(table: 'shows', id: mark.showId);
    if (show == null) return false;
    return database.storeEpisodeMark(mark, force: force);
  }

  /// The server's marks, as the snapshot pass does its other rows: one with a
  /// change queued here keeps this device's version, and so do the marks of a
  /// show with a change queued, which may carry them (`ShowMutationService`).
  /// A show update the server refused is no longer queued, so its marks give
  /// way to the server's with its position. An authoritative pass also
  /// removes marks the server lacks, except those of a show it lacks, as for
  /// recommenders. [showIds] are the server's shows.
  Future<void> _seedEpisodeMarks(
    List<Map<String, Object?>> rows, {
    required Set<String> showIds,
    required bool authoritative,
  }) async {
    final pendingShows = <String, bool>{};
    Future<bool> showPending(String showId) async =>
        pendingShows[showId] ??= await database.hasPendingOperationForEntity(
          profileId: profileId,
          entityType: 'show',
          entityId: showId,
        );
    final retained = <String>{};
    for (final row in rows) {
      final mark = LocalEpisodeMark.read(row, profileId: profileId);
      if (mark == null) continue;
      retained.add(mark.id);
      if (await showPending(mark.showId) ||
          await database.hasPendingOperationForEntity(
            profileId: profileId,
            entityType: _markEntityType,
            entityId: mark.id,
          )) {
        continue;
      }
      await _applyEpisodeMark(mark, force: authoritative);
    }
    if (!authoritative) return;
    for (final mark in await database.getEpisodeMarks(profileId: profileId)) {
      if (!showIds.contains(mark.showId) || await showPending(mark.showId)) {
        retained.add(mark.id);
      }
    }
    await database.deleteEntitiesNotIn(
      table: 'episode_marks',
      profileId: profileId,
      retainedIds: retained,
    );
  }

  /// Stores a recommender row from the server, unless this device no longer
  /// has its parent: a row without one would never be removed, and the
  /// parent's delete is on its way to the server.
  Future<bool> _applyRecommender(LocalRecommender row) async {
    final parent = await database.getEntityRow(
      table: row.parentKind == 'show' ? 'shows' : 'recommendations',
      id: row.parentId,
    );
    if (parent == null) return false;
    return database.insertRecommender(row);
  }

  LocalRecommender? _recommenderFromRow(Map<String, Object?> row) {
    final id = _asString(row['id']);
    final parentKind = _asString(row['parentKind']);
    final parentId = _asString(row['parentId']);
    final name = _asString(row['name']);
    if (id == null ||
        !recommenderParentKinds.contains(parentKind) ||
        parentId == null ||
        name == null) {
      return null;
    }
    return LocalRecommender(
      id: id,
      profileId: profileId,
      parentKind: parentKind!,
      parentId: parentId,
      contactId: _asString(row['contactId']),
      name: name,
      createdAt: _asInt(row['createdAt']) ?? 0,
    );
  }

  /// Stores a sent row from the server. One missing the friend or title, or
  /// with no known media type, cannot be matched, so it is skipped.
  Future<bool> _applySent(Map<String, Object?> row) async {
    final sent = _sentFromRow(row);
    if (sent == null) return false;
    await database.insertSentRecommendation(sent);
    return true;
  }

  LocalSentRecommendation? _sentFromRow(Map<String, Object?> row) {
    final id = _asString(row['id']);
    final friendProfileId = _asString(row['friendProfileId']);
    final title = _asString(row['title']);
    final mediaType = readMediaType(row['mediaType']);
    if (id == null ||
        friendProfileId == null ||
        title == null ||
        mediaType == null) {
      return null;
    }
    return LocalSentRecommendation(
      id: id,
      profileId: profileId,
      friendProfileId: friendProfileId,
      title: title,
      sentAt: _asInt(row['sentAt']) ?? 0,
      mediaType: mediaType,
      tmdbId: _asInt(row['tmdbId']),
    );
  }

  /// Stores a receipt from the server. One missing the friend or contact,
  /// or with no known media type, cannot be matched or pushed back, so it is
  /// skipped.
  Future<bool> _applyReceived(Map<String, Object?> row) async {
    final received = _receivedFromRow(row);
    if (received == null) return false;
    await database.insertReceivedRecommendation(received);
    return true;
  }

  LocalReceivedRecommendation? _receivedFromRow(Map<String, Object?> row) {
    final id = _asString(row['id']);
    final contactId = _asString(row['contactId']);
    final friendProfileId = _asString(row['friendProfileId']);
    final mediaType = readMediaType(row['mediaType']);
    if (id == null ||
        contactId == null ||
        friendProfileId == null ||
        mediaType == null) {
      return null;
    }
    return LocalReceivedRecommendation(
      id: id,
      profileId: profileId,
      contactId: contactId,
      friendProfileId: friendProfileId,
      receivedAt: _asInt(row['receivedAt']) ?? 0,
      mediaType: mediaType,
      tmdbId: _asInt(row['tmdbId']),
      title: _asString(row['title']),
    );
  }

  Future<void> _applyShow(
    String id,
    Map<String, Object?> payload,
    int createdAt, {
    bool authoritative = false,
  }) async {
    final normalizedPayload = _normalizeShowPayload(payload);
    final existing = await database.getEntityRow(table: 'shows', id: id);
    final incomingUpdatedAt =
        _asInt(normalizedPayload['updatedAt']) ?? createdAt;
    if (!authoritative &&
        !_shouldApplyIncomingChange(
          existing: existing,
          incomingUpdatedAt: incomingUpdatedAt,
        )) {
      return;
    }
    await database.upsertShow(
      _showFromPayload(id, normalizedPayload, incomingUpdatedAt, existing),
    );
  }

  LocalShow _showFromPayload(
    String id,
    Map<String, Object?> normalizedPayload,
    int incomingUpdatedAt,
    Map<String, Object?>? existing,
  ) {
    return LocalShow(
      id: id,
      profileId:
          _asString(normalizedPayload['profileId']) ??
          _asString(existing?['profileId']) ??
          profileId,
      title:
          _asString(normalizedPayload['title']) ??
          _asString(existing?['title']) ??
          'Unknown',
      status:
          _asString(normalizedPayload['status']) ??
          _asString(existing?['status']) ??
          'watching',
      service:
          _asString(normalizedPayload['service']) ??
          _asString(existing?['service']),
      isArchived:
          _asBool(normalizedPayload['isArchived']) ??
          _asBool(existing?['isArchived']) ??
          false,
      updatedAt: incomingUpdatedAt,
      rawJson: jsonEncode(normalizedPayload),
    );
  }

  Map<String, Object?> _normalizeShowPayload(Map<String, Object?> payload) {
    final normalized = <String, Object?>{...payload};
    final tmdbData = normalized['tmdbData'];
    if (tmdbData is String && tmdbData.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(tmdbData);
        if (decoded is Map<String, dynamic>) {
          normalized['tmdbData'] = decoded.cast<String, Object?>();
        }
      } catch (_) {
        // Leave malformed legacy payloads as-is; show metadata is optional.
      }
    }
    return normalized;
  }

  Future<List<LocalSource>> _fetchCanonicalSources() async {
    final rows = await syncClient.fetchSources();
    return rows
        .map(
          (row) => _sourceFromPayload(
            row,
            fallbackId: _asString(row['id']) ?? _uuid.v4(),
            fallbackUpdatedAt: _asInt(row['updatedAt']),
          ),
        )
        .toList();
  }

  Future<void> _reconcileCanonicalSources() async {
    final canonicalSources = await _fetchCanonicalSources();
    for (final source in canonicalSources) {
      final localSource = _sourceForLocalProfile(source);
      await _deleteSameNameLocalSourceDuplicate(
        localSource.id,
        localSource.name,
      );
      await database.upsertSource(localSource);
    }
  }

  Future<int> _pushLocalOnlySources(List<LocalSource> sources) async {
    if (sources.isEmpty) return 0;

    final operations = sources.map(_sourceCreateOperation).toList();
    final response = await syncClient.pushOperations(
      operations: operations,
      cursor: cursor,
    );
    final errorIds = response.errorOperationIds;
    var uploaded = 0;

    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      final operation = operations[i];
      if (errorIds.contains(operation.operationId)) continue;
      uploaded++;
      await database.deleteQueuedOperationsForEntity(
        profileId: profileId,
        entityType: 'source',
        entityId: source.id,
      );
    }

    if (response.needsReconcilePull) {
      await pullAndApply();
    }

    return uploaded;
  }

  SyncOperation _sourceCreateOperation(LocalSource source) {
    final payload = {...sourceCreatePayload(source), 'profileId': profileId};
    return SyncOperation(
      operationId: _uuid.v4(),
      deviceId: syncClient.deviceId,
      profileId: profileId,
      entityType: 'source',
      entityId: source.id,
      action: 'create',
      payload: payload,
      createdAt: source.updatedAt,
    );
  }

  LocalSource _sourceFromPayload(
    Map<String, Object?> payload, {
    required String fallbackId,
    int? fallbackUpdatedAt,
  }) {
    return LocalSource(
      id: _asString(payload['id']) ?? fallbackId,
      profileId: profileId,
      name: _asString(payload['name']) ?? 'Unknown',
      type: _asString(payload['type']) ?? 'streaming',
      isActive: _asBool(payload['isActive']) ?? true,
      networkName: _asString(payload['networkName']),
      aliasForSourceId: _asString(payload['aliasForSourceId']),
      providedBySourceId: _asString(payload['providedBySourceId']),
      suspendedAt: _asInt(payload['suspendedAt']),
      detailsVersion: _asInt(payload['detailsVersion']) ?? 1,
      availabilityVersion: _asInt(payload['availabilityVersion']) ?? 1,
      relationshipVersion: _asInt(payload['relationshipVersion']) ?? 1,
      updatedAt:
          _asInt(payload['updatedAt']) ??
          fallbackUpdatedAt ??
          DateTime.now().millisecondsSinceEpoch,
      rawJson: jsonEncode(payload),
    );
  }

  LocalSource _sourceForLocalProfile(LocalSource source) {
    return LocalSource(
      id: source.id,
      profileId: profileId,
      name: source.name,
      type: source.type,
      isActive: source.isActive,
      networkName: source.networkName,
      aliasForSourceId: source.aliasForSourceId,
      providedBySourceId: source.providedBySourceId,
      suspendedAt: source.suspendedAt,
      detailsVersion: source.detailsVersion,
      availabilityVersion: source.availabilityVersion,
      relationshipVersion: source.relationshipVersion,
      updatedAt: source.updatedAt,
      rawJson: source.rawJson,
    );
  }

  String _sourceNameKey(String name) {
    return name.trim().toLowerCase();
  }

  LocalSource? _findSourceByName(List<LocalSource> sources, String name) {
    final key = _sourceNameKey(name);
    for (final source in sources) {
      if (_sourceNameKey(source.name) == key) return source;
    }
    return null;
  }

  Future<void> _applySource(
    String id,
    Map<String, Object?> payload,
    int createdAt, {
    bool authoritative = false,
  }) async {
    final existing = await database.getEntityRow(table: 'sources', id: id);
    final incomingUpdatedAt = _asInt(payload['updatedAt']) ?? createdAt;
    if (!authoritative &&
        !_shouldApplyIncomingSourceChange(
          existing: existing,
          payload: payload,
          incomingUpdatedAt: incomingUpdatedAt,
        )) {
      return;
    }
    final source = _localSourceFromRow(
      id,
      payload,
      incomingUpdatedAt,
      existing,
    );
    await _deleteSameNameLocalSourceDuplicate(id, source.name);
    await database.upsertSource(source);
  }

  LocalSource _localSourceFromRow(
    String id,
    Map<String, Object?> payload,
    int incomingUpdatedAt,
    Map<String, Object?>? existing,
  ) {
    return LocalSource(
      id: id,
      profileId: profileId,
      name:
          _asString(payload['name']) ??
          _asString(existing?['name']) ??
          'Unknown',
      type:
          _asString(payload['type']) ??
          _asString(existing?['type']) ??
          'streaming',
      isActive:
          _asBool(payload['isActive']) ??
          _asBool(existing?['isActive']) ??
          true,
      networkName: _nullableStringField(payload, existing, 'networkName'),
      aliasForSourceId: _nullableStringField(
        payload,
        existing,
        'aliasForSourceId',
      ),
      providedBySourceId: _nullableStringField(
        payload,
        existing,
        'providedBySourceId',
      ),
      suspendedAt: payload.containsKey('suspendedAt')
          ? _asInt(payload['suspendedAt'])
          : _asInt(existing?['suspendedAt']),
      detailsVersion:
          _asInt(payload['detailsVersion']) ??
          _asInt(existing?['detailsVersion']) ??
          1,
      availabilityVersion:
          _asInt(payload['availabilityVersion']) ??
          _asInt(existing?['availabilityVersion']) ??
          1,
      relationshipVersion:
          _asInt(payload['relationshipVersion']) ??
          _asInt(existing?['relationshipVersion']) ??
          1,
      updatedAt: incomingUpdatedAt,
      rawJson: jsonEncode(payload),
    );
  }

  /// [takeTmdbData] stores the incoming TMDB details even when the rest of
  /// the row is not newer. Incoming rows without details keep the device's.
  Future<void> _applyRecommendation(
    String id,
    Map<String, Object?> payload,
    int createdAt, {
    bool authoritative = false,
    bool takeTmdbData = false,
  }) async {
    final existing = await database.getEntityRow(
      table: 'recommendations',
      id: id,
    );
    final incomingUpdatedAt = _asInt(payload['updatedAt']) ?? createdAt;
    final incomingTmdbData = recommendationTmdbData(payload);
    if (!authoritative &&
        !_shouldApplyIncomingChange(
          existing: existing,
          incomingUpdatedAt: incomingUpdatedAt,
        )) {
      if (takeTmdbData && existing != null && incomingTmdbData != null) {
        await database.storeRecommendationTmdbData(
          id: id,
          tmdbData: incomingTmdbData,
        );
      }
      return;
    }
    await database.upsertRecommendation(
      _recommendationFromPayload(id, payload, incomingUpdatedAt, existing),
    );
  }

  /// Incoming rows without TMDB details keep the device's.
  LocalRecommendation _recommendationFromPayload(
    String id,
    Map<String, Object?> payload,
    int incomingUpdatedAt,
    Map<String, Object?>? existing,
  ) {
    final incomingTmdbData = recommendationTmdbData(payload);
    final localTmdbData = existing == null
        ? null
        : LocalRecommendation.fromRow(existing).tmdbData;
    if (incomingTmdbData != null) {
      payload = {...payload, 'tmdbData': incomingTmdbData};
    } else if (localTmdbData != null) {
      payload = {...payload, 'tmdbData': localTmdbData};
    }
    return LocalRecommendation(
      id: id,
      profileId:
          _asString(payload['profileId']) ??
          _asString(existing?['profileId']) ??
          profileId,
      title:
          _asString(payload['title']) ??
          _asString(existing?['title']) ??
          'Unknown',
      notes: _nullableStringField(payload, existing, 'notes'),
      service: _nullableStringField(payload, existing, 'service'),
      updatedAt: incomingUpdatedAt,
      rawJson: jsonEncode(payload),
    );
  }

  Future<void> _applyContact(
    String id,
    Map<String, Object?> payload,
    int createdAt, {
    bool authoritative = false,
  }) async {
    final existing = await database.getEntityRow(table: 'contacts', id: id);
    final incomingUpdatedAt = _asInt(payload['updatedAt']) ?? createdAt;
    if (!authoritative &&
        !_shouldApplyIncomingChange(
          existing: existing,
          incomingUpdatedAt: incomingUpdatedAt,
        )) {
      return;
    }
    await database.upsertContact(
      _contactFromPayload(id, payload, incomingUpdatedAt, existing),
    );
  }

  LocalContact _contactFromPayload(
    String id,
    Map<String, Object?> payload,
    int incomingUpdatedAt,
    Map<String, Object?>? existing,
  ) {
    return LocalContact(
      id: id,
      profileId:
          _asString(payload['profileId']) ??
          _asString(existing?['profileId']) ??
          profileId,
      name:
          _asString(payload['name']) ??
          _asString(existing?['name']) ??
          'Unknown',
      friendProfileId: _nullableStringField(
        payload,
        existing,
        'friendProfileId',
      ),
      updatedAt: incomingUpdatedAt,
      rawJson: jsonEncode(payload),
    );
  }

  bool _shouldApplyIncomingChange({
    required Map<String, Object?>? existing,
    required int incomingUpdatedAt,
  }) {
    final existingUpdatedAt = _asInt(existing?['updatedAt']);
    return existingUpdatedAt == null || incomingUpdatedAt >= existingUpdatedAt;
  }

  bool _shouldApplyIncomingSourceChange({
    required Map<String, Object?>? existing,
    required Map<String, Object?> payload,
    required int incomingUpdatedAt,
  }) {
    if (existing == null) return true;

    final versionIsNewer = _incomingVersionIsNewer(
      payload,
      existing,
      'detailsVersion',
    );
    if (versionIsNewer ||
        _incomingVersionIsNewer(payload, existing, 'availabilityVersion') ||
        _incomingVersionIsNewer(payload, existing, 'relationshipVersion')) {
      return true;
    }

    return _shouldApplyIncomingChange(
      existing: existing,
      incomingUpdatedAt: incomingUpdatedAt,
    );
  }

  Future<void> _deleteSameNameLocalSourceDuplicate(
    String incomingId,
    String incomingName,
  ) async {
    final duplicate = _findSourceByName(
      await database.getSources(profileId: profileId),
      incomingName,
    );
    if (duplicate == null || duplicate.id == incomingId) return;

    await database.deleteEntity(table: 'sources', id: duplicate.id);
    await database.deleteQueuedOperationsForEntity(
      profileId: profileId,
      entityType: 'source',
      entityId: duplicate.id,
    );
  }

  bool _incomingVersionIsNewer(
    Map<String, Object?> payload,
    Map<String, Object?> existing,
    String key,
  ) {
    final incoming = _asInt(payload[key]);
    if (incoming == null) return false;
    final current = _asInt(existing[key]) ?? 1;
    return incoming > current;
  }

  String? _tableForEntityType(String entityType) {
    if (entityType == 'show' || entityType == 'shows') return 'shows';
    if (_isSourceEntity(entityType)) return 'sources';
    if (entityType == 'recommendation' || entityType == 'recommendations') {
      return 'recommendations';
    }
    if (entityType == 'contact' || entityType == 'contacts') return 'contacts';
    return null;
  }

  bool _isDeleteAction(String action) {
    return action == 'delete' ||
        action == 'remove' ||
        action == 'archive-delete';
  }

  /// Whether the server refused [item] because the scope it belongs to was
  /// reset. A source change belongs to the household list while this
  /// device shares it ([householdSourcesGeneration] set), and to the
  /// profile otherwise.
  bool _refusedForReset(LocalSyncQueueItem item, SyncPushResponse response) {
    if (!response.errorOperationIds.contains(item.operationId)) return false;
    final isSource = _isSourceEntity(item.entityType.toLowerCase());
    final householdScoped = isSource && householdSourcesGeneration != null;
    return householdScoped
        ? response.householdSourcesResetRequired
        : response.profileResetRequired;
  }

  bool _isSourceEntity(String entityType) {
    return entityType == 'source' || entityType == 'sources';
  }

  String? _asString(Object? value) {
    if (value == null) return null;
    return value.toString();
  }

  int _rowTimestamp(Map<String, Object?> row) {
    return _asInt(row['updatedAt']) ?? DateTime.now().millisecondsSinceEpoch;
  }

  String? _nullableStringField(
    Map<String, Object?> payload,
    Map<String, Object?>? existing,
    String key,
  ) {
    if (payload.containsKey(key)) return _asString(payload[key]);
    return _asString(existing?[key]);
  }

  bool? _asBool(Object? value) {
    if (value == null) return null;
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    return null;
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  SyncOperation _toSyncOperation(LocalSyncQueueItem item) {
    return SyncOperation(
      operationId: item.operationId,
      deviceId: syncClient.deviceId,
      profileId: item.profileId,
      entityType: item.entityType,
      entityId: item.entityId,
      action: item.action,
      payload: _decodePayload(item.payloadJson),
      createdAt: item.createdAt,
      appliedAt: item.appliedAt,
    );
  }

  Map<String, Object?>? _decodePayload(String? payloadJson) {
    if (payloadJson == null || payloadJson.isEmpty) return null;
    final decoded = jsonDecode(payloadJson);
    if (decoded is Map<String, dynamic>) {
      return decoded.cast<String, Object?>();
    }
    if (decoded is Map<String, Object?>) {
      return decoded;
    }
    return null;
  }
}

class ProfileSnapshotSeedResult {
  const ProfileSnapshotSeedResult({
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    this.prunedShows = 0,
    this.prunedSources = 0,
    this.prunedRecommendations = 0,
    this.prunedContacts = 0,
  });

  final int shows;
  final int sources;
  final int recommendations;
  final int contacts;
  final int prunedShows;
  final int prunedSources;
  final int prunedRecommendations;
  final int prunedContacts;
}

class PushResult {
  const PushResult({required this.applied, this.conflicted = false});

  /// How many changes the server took.
  final int applied;

  /// Whether the server refused some as collisions with changes made since
  /// this device pulled. They stay queued.
  final bool conflicted;
}

class PullApplyResult {
  const PullApplyResult({
    required this.cursor,
    required this.latestSequence,
    required this.appliedCount,
    required this.snapshotRequired,
  });

  final int cursor;
  final int latestSequence;
  final int appliedCount;
  final bool snapshotRequired;
}

class HouseholdSourceMergeResult {
  const HouseholdSourceMergeResult({
    required this.uploaded,
    required this.downloaded,
    required this.replacedLocal,
  });

  final int uploaded;
  final int downloaded;
  final int replacedLocal;
}
