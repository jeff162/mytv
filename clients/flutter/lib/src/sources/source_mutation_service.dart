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

  /// Saves an edit made from [source], the copy the caller drew, onto the
  /// row as it is stored now:
  ///
  /// - A field set to what [source] already has is one the edit leaves
  ///   alone, so a change pulled while the edit was open is kept. A suspend
  ///   and its date go together, and so do the two links, because each pair
  ///   is one setting.
  /// - Each version comes from the stored row, so a second edit made before
  ///   the screen redraws builds on the first, rather than repeating its
  ///   base version and being refused as stale.
  /// - A source deleted meanwhile stays deleted: the edit is dropped.
  ///
  /// [at] is the edit's time, for one of several changes queued together
  /// that must be sent in the order they were made.
  Future<void> updateSource(
    LocalSource source, {
    int? at,
    required String name,
    required String type,
    required String? networkName,
    required String? aliasForSourceId,
    required String? providedBySourceId,
    required int? suspendedAt,
    required bool isActive,
  }) async {
    final normalizedAliasForSourceId = SourceHelper.normalizeOptionalValue(
      aliasForSourceId,
    );
    final normalizedProvidedBySourceId = normalizedAliasForSourceId != null
        ? null
        : SourceHelper.normalizeOptionalValue(providedBySourceId);
    final edit = <String, Object?>{
      if (name != source.name) 'name': name,
      if (type != source.type) 'type': type,
      if (networkName != source.networkName) 'networkName': networkName,
      if (isActive != source.isActive || suspendedAt != source.suspendedAt) ...{
        'isActive': isActive,
        'suspendedAt': suspendedAt,
      },
      if (normalizedAliasForSourceId != source.aliasForSourceId ||
          normalizedProvidedBySourceId != source.providedBySourceId) ...{
        'aliasForSourceId': normalizedAliasForSourceId,
        'providedBySourceId': normalizedProvidedBySourceId,
      },
    };
    if (edit.isEmpty) return;

    await database.transaction(() async {
      final current = await database.getSource(
        profileId: source.profileId,
        id: source.id,
      );
      if (current == null) return;
      final stored = <String, Object?>{
        'name': current.name,
        'type': current.type,
        'networkName': current.networkName,
        'isActive': current.isActive,
        'suspendedAt': current.suspendedAt,
        'aliasForSourceId': current.aliasForSourceId,
        'providedBySourceId': current.providedBySourceId,
      };
      final next = {...stored, ...edit};
      bool changes(List<String> group) =>
          group.any((field) => next[field] != stored[field]);
      final changesDetails = changes(const ['name', 'type', 'networkName']);
      final changesAvailability = changes(const ['isActive', 'suspendedAt']);
      final changesRelationships = changes(const [
        'aliasForSourceId',
        'providedBySourceId',
      ]);
      // Nothing changed, so there is nothing to save or send.
      if (!changesDetails && !changesAvailability && !changesRelationships) {
        return;
      }
      final now = at ?? DateTime.now().millisecondsSinceEpoch;
      final nextDetailsVersion = changesDetails
          ? current.detailsVersion + 1
          : current.detailsVersion;
      final nextAvailabilityVersion = changesAvailability
          ? current.availabilityVersion + 1
          : current.availabilityVersion;
      final nextRelationshipVersion = changesRelationships
          ? current.relationshipVersion + 1
          : current.relationshipVersion;
      final payload = <String, Object?>{
        'id': current.id,
        'profileId': current.profileId,
        ...next,
        'detailsVersion': nextDetailsVersion,
        'availabilityVersion': nextAvailabilityVersion,
        'relationshipVersion': nextRelationshipVersion,
        'updatedAt': now,
      };
      // The server applies every field it is sent, so the update carries
      // only the groups that changed, each whole and with the version it
      // started from. Sending the others would write this device's copy of
      // them over newer changes from elsewhere (a rename would undo a
      // suspend).
      final operation = <String, Object?>{
        'id': current.id,
        'profileId': current.profileId,
        if (changesDetails) ...{
          'name': next['name'],
          'type': next['type'],
          'networkName': next['networkName'],
        },
        if (changesAvailability) ...{
          'isActive': next['isActive'],
          'suspendedAt': next['suspendedAt'],
        },
        if (changesRelationships) ...{
          'aliasForSourceId': next['aliasForSourceId'],
          'providedBySourceId': next['providedBySourceId'],
        },
        'baseVersions': {
          if (changesDetails) 'details': current.detailsVersion,
          if (changesAvailability) 'availability': current.availabilityVersion,
          if (changesRelationships)
            'relationships': current.relationshipVersion,
        },
        'updatedAt': now,
      };

      await database.upsertSource(
        LocalSource(
          id: current.id,
          profileId: current.profileId,
          name: next['name'] as String,
          type: next['type'] as String,
          isActive: next['isActive'] as bool,
          networkName: next['networkName'] as String?,
          aliasForSourceId: next['aliasForSourceId'] as String?,
          providedBySourceId: next['providedBySourceId'] as String?,
          suspendedAt: next['suspendedAt'] as int?,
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
          profileId: current.profileId,
          entityType: 'source',
          entityId: current.id,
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
