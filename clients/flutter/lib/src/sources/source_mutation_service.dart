// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../session/session_bootstrap.dart';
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
    required int? suspendedAt,
  }) async {
    // The list the profile uses: its own or the household's, under whose
    // id the source is kept and its change is queued.
    final profileId = await SessionBootstrapService.sourceScopeId(
      database,
      await profileIdProvider() ?? 'flutter-demo-profile',
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final sourceId = _uuid.v4();
    final operationId = _uuid.v4();
    final normalizedAliasForSourceId = SourceHelper.normalizeOptionalValue(
      aliasForSourceId,
    );
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : SourceHelper.normalizeOptionalValue(providedBySourceId);
    final payload = <String, Object?>{
      'id': sourceId,
      'profileId': profileId,
      'name': name,
      'type': type,
      'isActive': true,
      'networkName': networkName,
      'aliasForSourceId': normalizedAliasForSourceId,
      'providedBySourceId': normalizedProvidedBySourceId,
      'suspendedAt': suspendedAt,
      'detailsVersion': 1,
      'availabilityVersion': 1,
      'relationshipVersion': 1,
      'updatedAt': now,
    };

    await database.transaction(() async {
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
          suspendedAt: suspendedAt,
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
    });
  }

  Future<void> updateSource(
    LocalSource source, {
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required int? suspendedAt,
    required bool isActive,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalizedAliasForSourceId = SourceHelper.normalizeOptionalValue(
      aliasForSourceId,
    );
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : SourceHelper.normalizeOptionalValue(providedBySourceId);
    final changesDetails =
        name != source.name ||
        type != source.type ||
        networkName != source.networkName;
    final changesAvailability =
        isActive != source.isActive || suspendedAt != source.suspendedAt;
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
    // Nothing changed, so there is nothing to save or send.
    if (!changesDetails && !changesAvailability && !changesRelationships) {
      return;
    }
    final payload = <String, Object?>{
      'id': source.id,
      'profileId': source.profileId,
      'name': name,
      'type': type,
      'isActive': isActive,
      'networkName': networkName,
      'aliasForSourceId': normalizedAliasForSourceId,
      'providedBySourceId': normalizedProvidedBySourceId,
      'suspendedAt': suspendedAt,
      'detailsVersion': nextDetailsVersion,
      'availabilityVersion': nextAvailabilityVersion,
      'relationshipVersion': nextRelationshipVersion,
      'updatedAt': now,
    };
    // The server applies every field it is sent, so the update carries only
    // the groups that changed, each whole and with the version it started
    // from. Sending the others would write this device's copy of them over
    // newer changes from elsewhere (a rename would undo a suspend).
    final operation = <String, Object?>{
      'id': source.id,
      'profileId': source.profileId,
      if (changesDetails) ...{
        'name': name,
        'type': type,
        'networkName': networkName,
      },
      if (changesAvailability) ...{
        'isActive': isActive,
        'suspendedAt': suspendedAt,
      },
      if (changesRelationships) ...{
        'aliasForSourceId': normalizedAliasForSourceId,
        'providedBySourceId': normalizedProvidedBySourceId,
      },
      'baseVersions': {
        if (changesDetails) 'details': source.detailsVersion,
        if (changesAvailability) 'availability': source.availabilityVersion,
        if (changesRelationships) 'relationships': source.relationshipVersion,
      },
      'updatedAt': now,
    };

    await database.transaction(() async {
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
          suspendedAt: suspendedAt,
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
          payloadJson: jsonEncode(operation),
          createdAt: now,
        ),
      );
    });
  }

  Future<void> deleteSource(LocalSource source) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await database.transaction(() async {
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
    });
  }
}
