// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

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
      'detailsVersion': 1,
      'availabilityVersion': 1,
      'relationshipVersion': 1,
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
        detailsVersion: 1,
        availabilityVersion: 1,
        relationshipVersion: 1,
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
    final changesDetails =
        name != source.name ||
        type != source.type ||
        networkName != source.networkName;
    final changesAvailability =
        isActive != source.isActive ||
        normalizedSuspendedAt != source.suspendedAt;
    final changesRelationships =
        normalizedAliasForSourceId != source.aliasForSourceId ||
        normalizedProvidedBySourceId != source.providedBySourceId;
    final nextDetailsVersion = changesDetails
        ? source.detailsVersion + 1
        : source.detailsVersion;
    final nextAvailabilityVersion = changesAvailability
        ? source.availabilityVersion + 1
        : source.availabilityVersion;
    final nextRelationshipVersion = changesRelationships
        ? source.relationshipVersion + 1
        : source.relationshipVersion;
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
      'baseVersions': {
        if (changesDetails) 'details': source.detailsVersion,
        if (changesAvailability) 'availability': source.availabilityVersion,
        if (changesRelationships) 'relationships': source.relationshipVersion,
      },
      'detailsVersion': nextDetailsVersion,
      'availabilityVersion': nextAvailabilityVersion,
      'relationshipVersion': nextRelationshipVersion,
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
        detailsVersion: nextDetailsVersion,
        availabilityVersion: nextAvailabilityVersion,
        relationshipVersion: nextRelationshipVersion,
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
