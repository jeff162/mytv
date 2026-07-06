import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import 'source_helper.dart';

class SourceMutationService {
  SourceMutationService({
    required this.database,
    required this.profileIdProvider,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Future<String?> Function() profileIdProvider;
  final Uuid _uuid;

  Future<void> createSource({
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required String? suspendedAt,
  }) async {
    final profileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final sourceId = _uuid.v4();
    final operationId = _uuid.v4();
    final normalizedAliasForSourceId = SourceHelper.normalizeOptionalValue(
      aliasForSourceId,
    );
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : SourceHelper.normalizeOptionalValue(providedBySourceId);
    final normalizedSuspendedAt = SourceHelper.normalizeOptionalValue(
      suspendedAt,
    );
    final payload = <String, Object?>{
      'id': sourceId,
      'profileId': profileId,
      'name': name,
      'type': type,
      'isActive': true,
      'networkName': networkName,
      'aliasForSourceId': normalizedAliasForSourceId,
      'providedBySourceId': normalizedProvidedBySourceId,
      'suspendedAt': normalizedSuspendedAt,
      'updatedAt': now,
    };

    await database.upsertSource(
      LocalSource(
        id: sourceId,
        profileId: profileId,
        name: name,
        type: type,
        isActive: true,
        networkName: networkName,
        aliasForSourceId: normalizedAliasForSourceId,
        providedBySourceId: normalizedProvidedBySourceId,
        suspendedAt: normalizedSuspendedAt,
        updatedAt: now,
        rawJson: jsonEncode(payload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'source',
        entityId: sourceId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }

  Future<void> updateSource(
    LocalSource source, {
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required String? suspendedAt,
    required bool isActive,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final normalizedAliasForSourceId = SourceHelper.normalizeOptionalValue(
      aliasForSourceId,
    );
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : SourceHelper.normalizeOptionalValue(providedBySourceId);
    final normalizedSuspendedAt = SourceHelper.normalizeOptionalValue(
      suspendedAt,
    );
    final payload = <String, Object?>{
      'id': source.id,
      'profileId': source.profileId,
      'name': name,
      'type': type,
      'isActive': isActive,
      'networkName': networkName,
      'aliasForSourceId': normalizedAliasForSourceId,
      'providedBySourceId': normalizedProvidedBySourceId,
      'suspendedAt': normalizedSuspendedAt,
      'updatedAt': now,
    };

    await database.upsertSource(
      LocalSource(
        id: source.id,
        profileId: source.profileId,
        name: name,
        type: type,
        isActive: isActive,
        networkName: networkName,
        aliasForSourceId: normalizedAliasForSourceId,
        providedBySourceId: normalizedProvidedBySourceId,
        suspendedAt: normalizedSuspendedAt,
        updatedAt: now,
        rawJson: jsonEncode(payload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: source.profileId,
        entityType: 'source',
        entityId: source.id,
        action: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }

  Future<void> deleteSource(LocalSource source) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await database.deleteEntity(table: 'sources', id: source.id);
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: source.profileId,
        entityType: 'source',
        entityId: source.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': source.id,
          'profileId': source.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );
  }
}
