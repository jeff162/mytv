// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';

class RecommendationMutationService {
  RecommendationMutationService({
    required this.database,
    required this.profileIdProvider,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Future<String?> Function() profileIdProvider;
  final Uuid _uuid;

  Future<void> createRecommendation({
    required String title,
    required String? recommender,
    required String? service,
    required String? notes,
  }) async {
    final profileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
    final recommendationId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = <String, Object?>{
      'id': recommendationId,
      'profileId': profileId,
      'title': title,
      'recommender': recommender,
      'service': service,
      'notes': notes,
      'updatedAt': now,
    };

    await database.upsertRecommendation(
      LocalRecommendation(
        id: recommendationId,
        profileId: profileId,
        title: title,
        updatedAt: now,
        recommender: recommender,
        service: service,
        notes: notes,
        rawJson: jsonEncode(payload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'recommendation',
        entityId: recommendationId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }

  Future<void> updateRecommendation(
    LocalRecommendation recommendation, {
    required String title,
    required String? recommender,
    required String? service,
    required String? notes,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final payload = <String, Object?>{
      'id': recommendation.id,
      'profileId': recommendation.profileId,
      'title': title,
      'recommender': recommender,
      'service': service,
      'notes': notes,
      'updatedAt': now,
    };

    await database.upsertRecommendation(
      LocalRecommendation(
        id: recommendation.id,
        profileId: recommendation.profileId,
        title: title,
        updatedAt: now,
        recommender: recommender,
        service: service,
        notes: notes,
        rawJson: jsonEncode(payload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'recommendation',
        entityId: recommendation.id,
        action: 'update',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }

  Future<void> deleteRecommendation(LocalRecommendation recommendation) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await database.deleteEntity(
      table: 'recommendations',
      id: recommendation.id,
    );
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'recommendation',
        entityId: recommendation.id,
        action: 'delete',
        payloadJson: jsonEncode({
          'id': recommendation.id,
          'profileId': recommendation.profileId,
          'updatedAt': now,
        }),
        createdAt: now,
      ),
    );
  }

  Future<void> acceptRecommendation(LocalRecommendation recommendation) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final showId = _uuid.v4();
    final showPayload = <String, Object?>{
      'id': showId,
      'profileId': recommendation.profileId,
      'title': recommendation.title,
      'service': recommendation.service,
      'status': 'watching',
      'isArchived': false,
      'updatedAt': now,
      'acceptedFromRecommendationId': recommendation.id,
    };

    await database.upsertShow(
      LocalShow(
        id: showId,
        profileId: recommendation.profileId,
        title: recommendation.title,
        status: 'watching',
        updatedAt: now,
        service: recommendation.service,
        rawJson: jsonEncode(showPayload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: recommendation.profileId,
        entityType: 'show',
        entityId: showId,
        action: 'create',
        payloadJson: jsonEncode(showPayload),
        createdAt: now,
      ),
    );

    await deleteRecommendation(recommendation);
  }
}
