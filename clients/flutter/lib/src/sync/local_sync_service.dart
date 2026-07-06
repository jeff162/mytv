import 'dart:convert';

import '../local/local_database.dart';
import '../local/local_models.dart';
import 'sync_client.dart';
import 'sync_types.dart';

class LocalSyncService {
  LocalSyncService({
    required this.database,
    required this.syncClient,
    required this.profileId,
    this.batchSize = 200,
  });

  final LocalDatabase database;
  final SyncClient syncClient;
  final String profileId;
  final int batchSize;

  Future<int> pushQueuedOperations() async {
    final queued = await database.getQueuedOperations(
      profileId: profileId,
      limit: batchSize,
    );
    if (queued.isEmpty) return 0;

    final syncOps = queued.map(_toSyncOperation).toList();
    await syncClient.pushOperations(operations: syncOps);

    final appliedIds = queued.map((item) => item.operationId).toList();
    await database.markOperationsApplied(appliedIds);
    await database.purgeAppliedOperations(profileId: profileId);

    return syncOps.length;
  }

  Future<PullApplyResult> pullAndApply({int since = 0}) async {
    var cursor = since;
    var latestSequence = since;
    var totalApplied = 0;

    while (true) {
      final response = await syncClient.pullOperations(
        since: cursor,
        limit: batchSize,
      );
      cursor = response.cursor;
      latestSequence = response.latestSequence;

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
        );
      }
    }
  }

  Future<bool> _applyPulledOperation(SyncOperation operation) async {
    final entityType = operation.entityType.toLowerCase();
    final action = operation.action.toLowerCase();
    final payload = operation.payload ?? const <String, Object?>{};
    final entityId = operation.entityId ?? _asString(payload['id']);
    if (entityId == null || entityId.isEmpty) return false;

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
    if (entityType == 'source' || entityType == 'sources') {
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

    return false;
  }

  Future<void> _applyShow(
    String id,
    Map<String, Object?> payload,
    String createdAt,
  ) async {
    final existing = await database.getEntityRow(table: 'shows', id: id);
    final incomingUpdatedAt = _asString(payload['updatedAt']) ?? createdAt;
    if (!_shouldApplyIncomingChange(
      existing: existing,
      incomingUpdatedAt: incomingUpdatedAt,
    )) {
      return;
    }
    await database.upsertShow(
      LocalShow(
        id: id,
        profileId:
            _asString(payload['profileId']) ??
            _asString(existing?['profileId']) ??
            profileId,
        title:
            _asString(payload['title']) ??
            _asString(existing?['title']) ??
            'Unknown',
        status:
            _asString(payload['status']) ??
            _asString(existing?['status']) ??
            'watching',
        service:
            _asString(payload['service']) ?? _asString(existing?['service']),
        isArchived:
            _asBool(payload['isArchived']) ??
            _asBool(existing?['isArchived']) ??
            false,
        updatedAt: incomingUpdatedAt,
        rawJson: jsonEncode(payload),
      ),
    );
  }

  Future<void> _applySource(
    String id,
    Map<String, Object?> payload,
    String createdAt,
  ) async {
    final existing = await database.getEntityRow(table: 'sources', id: id);
    final incomingUpdatedAt = _asString(payload['updatedAt']) ?? createdAt;
    if (!_shouldApplyIncomingChange(
      existing: existing,
      incomingUpdatedAt: incomingUpdatedAt,
    )) {
      return;
    }
    await database.upsertSource(
      LocalSource(
        id: id,
        profileId:
            _asString(payload['profileId']) ??
            _asString(existing?['profileId']) ??
            profileId,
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
        networkName:
            _asString(payload['networkName']) ??
            _asString(existing?['networkName']),
        aliasForSourceId:
            _asString(payload['aliasForSourceId']) ??
            _asString(existing?['aliasForSourceId']),
        providedBySourceId:
            _asString(payload['providedBySourceId']) ??
            _asString(existing?['providedBySourceId']),
        suspendedAt:
            _asString(payload['suspendedAt']) ??
            _asString(existing?['suspendedAt']),
        updatedAt: incomingUpdatedAt,
        rawJson: jsonEncode(payload),
      ),
    );
  }

  Future<void> _applyRecommendation(
    String id,
    Map<String, Object?> payload,
    String createdAt,
  ) async {
    final existing = await database.getEntityRow(
      table: 'recommendations',
      id: id,
    );
    final incomingUpdatedAt = _asString(payload['updatedAt']) ?? createdAt;
    if (!_shouldApplyIncomingChange(
      existing: existing,
      incomingUpdatedAt: incomingUpdatedAt,
    )) {
      return;
    }
    await database.upsertRecommendation(
      LocalRecommendation(
        id: id,
        profileId:
            _asString(payload['profileId']) ??
            _asString(existing?['profileId']) ??
            profileId,
        title:
            _asString(payload['title']) ??
            _asString(existing?['title']) ??
            'Unknown',
        recommender:
            _asString(payload['recommender']) ??
            _asString(existing?['recommender']),
        notes: _asString(payload['notes']) ?? _asString(existing?['notes']),
        service:
            _asString(payload['service']) ?? _asString(existing?['service']),
        updatedAt: incomingUpdatedAt,
        rawJson: jsonEncode(payload),
      ),
    );
  }

  Future<void> _applyContact(
    String id,
    Map<String, Object?> payload,
    String createdAt,
  ) async {
    final existing = await database.getEntityRow(table: 'contacts', id: id);
    final incomingUpdatedAt = _asString(payload['updatedAt']) ?? createdAt;
    if (!_shouldApplyIncomingChange(
      existing: existing,
      incomingUpdatedAt: incomingUpdatedAt,
    )) {
      return;
    }
    await database.upsertContact(
      LocalContact(
        id: id,
        profileId:
            _asString(payload['profileId']) ??
            _asString(existing?['profileId']) ??
            profileId,
        name:
            _asString(payload['name']) ??
            _asString(existing?['name']) ??
            'Unknown',
        friendProfileId:
            _asString(payload['friendProfileId']) ??
            _asString(existing?['friendProfileId']),
        secret: _asString(payload['secret']) ?? _asString(existing?['secret']),
        updatedAt: incomingUpdatedAt,
        rawJson: jsonEncode(payload),
      ),
    );
  }

  bool _shouldApplyIncomingChange({
    required Map<String, Object?>? existing,
    required String incomingUpdatedAt,
  }) {
    final existingUpdatedAt = _asString(existing?['updatedAt']);
    if (existingUpdatedAt == null || existingUpdatedAt.isEmpty) {
      return true;
    }

    final incomingTime = DateTime.tryParse(incomingUpdatedAt)?.toUtc();
    final existingTime = DateTime.tryParse(existingUpdatedAt)?.toUtc();
    if (incomingTime == null || existingTime == null) {
      return true;
    }

    return !incomingTime.isBefore(existingTime);
  }

  String? _tableForEntityType(String entityType) {
    if (entityType == 'show' || entityType == 'shows') return 'shows';
    if (entityType == 'source' || entityType == 'sources') return 'sources';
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

  String? _asString(Object? value) {
    if (value == null) return null;
    return value.toString();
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

class PullApplyResult {
  const PullApplyResult({
    required this.cursor,
    required this.latestSequence,
    required this.appliedCount,
  });

  final int cursor;
  final int latestSequence;
  final int appliedCount;
}
