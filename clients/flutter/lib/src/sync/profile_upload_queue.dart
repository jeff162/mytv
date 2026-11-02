// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';

/// Queues a profile's current shows, recommendations and contacts as
/// creates, for a profile the server no longer has. Their earlier changes
/// were sent and cleared from the queue, so without this, adding the
/// profile to a server again would leave the server empty. These are the
/// tables the server's profile delete clears; sources survive it.
Future<void> requeueProfileForUpload(
  LocalDatabase database,
  String profileId, {
  Uuid uuid = const Uuid(),
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  Future<void> enqueue(
    String entityType,
    String id,
    int updatedAt,
    String? rawJson,
    Map<String, Object?> fields,
  ) async {
    final payload = <String, Object?>{
      ..._decodeRawPayload(rawJson),
      ...fields,
      'id': id,
      'profileId': profileId,
      'updatedAt': updatedAt,
    }..remove('baseVersions');
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: uuid.v4(),
        profileId: profileId,
        entityType: entityType,
        entityId: id,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }

  for (final show in await database.getShows(profileId: profileId)) {
    await enqueue('show', show.id, show.updatedAt, show.rawJson, {
      'title': show.title,
      'status': show.status,
      'service': show.service,
      'isArchived': show.isArchived,
    });
  }
  for (final rec in await database.getRecommendations(profileId: profileId)) {
    await enqueue('recommendation', rec.id, rec.updatedAt, rec.rawJson, {
      'title': rec.title,
      'recommender': rec.recommender,
      'service': rec.service,
      'notes': rec.notes,
    });
  }
  for (final contact in await database.getContacts(profileId: profileId)) {
    await enqueue('contact', contact.id, contact.updatedAt, contact.rawJson, {
      'name': contact.name,
      'friendProfileId': contact.friendProfileId,
      'secret': contact.secret,
    });
  }
}

Map<String, Object?> _decodeRawPayload(String? rawJson) {
  if (rawJson == null || rawJson.isEmpty) return const {};
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is Map) return decoded.cast<String, Object?>();
  } on FormatException {
    return const {};
  }
  return const {};
}
