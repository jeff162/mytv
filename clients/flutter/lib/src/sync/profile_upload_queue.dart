// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../recommendations/recommender_rows.dart';
import '../shows/episode_marks.dart';
import '../sources/source_helper.dart';

/// Queues a profile's current own sources, shows with their episode marks,
/// recommendations, contacts and recommender rows as creates, for a profile
/// the server no longer has. Their earlier changes were sent and cleared
/// from the queue, so without this, adding the profile to a server again
/// would leave the server empty. These are the tables the server's profile
/// delete clears (`server/services/profileDeletion.ts`). A create the
/// server already has is ignored there, so one still queued from before
/// does no harm.
Future<void> requeueProfileForUpload(
  LocalDatabase database,
  String profileId, {
  Uuid uuid = const Uuid(),
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final marks = EpisodeMarks(database: database, uuid: uuid);
  Future<void> enqueue(
    String entityType,
    String id,
    Map<String, Object?> payload,
  ) async {
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: uuid.v4(),
        profileId: profileId,
        entityType: entityType,
        entityId: id,
        action: 'create',
        payloadJson: jsonEncode({...payload, 'profileId': profileId}),
        createdAt: now,
      ),
    );
  }

  await database.transaction(() async {
    // First, as shows name their service; each after the sources it links
    // to.
    for (final source in SourceHelper.linkedFirst(
      await database.getSources(profileId: profileId),
    )) {
      await enqueue('source', source.id, sourceCreatePayload(source));
    }
    for (final show in await database.getShows(profileId: profileId)) {
      await enqueue('show', show.id, showCreatePayload(show));
      await marks.requeueForShow(
        profileId: profileId,
        showId: show.id,
        at: now,
      );
    }
    for (final rec in await database.getRecommendations(profileId: profileId)) {
      await enqueue('recommendation', rec.id, recommendationCreatePayload(rec));
    }
    for (final contact in await database.getContacts(profileId: profileId)) {
      await enqueue('contact', contact.id, contactCreatePayload(contact));
    }
    // After the friends they link to.
    final recommenders = RecommenderRows(database: database, uuid: uuid);
    final parents = {
      for (final row in await database.getRecommenders(profileId: profileId))
        (row.parentKind, row.parentId),
    };
    for (final (parentKind, parentId) in parents) {
      await recommenders.requeueForParent(
        profileId: profileId,
        parentKind: parentKind,
        parentId: parentId,
        at: now,
      );
    }
  });
}

/// A create of this device's whole row from [table], as stored, or null
/// for a table that is not synced this way.
Map<String, Object?>? createPayloadForRow(
  String table,
  Map<String, Object?> row,
) => switch (table) {
  'shows' => showCreatePayload(LocalShow.fromRow(row)),
  'sources' => sourceCreatePayload(LocalSource.fromRow(row)),
  'recommendations' => recommendationCreatePayload(
    LocalRecommendation.fromRow(row),
  ),
  'contacts' => contactCreatePayload(LocalContact.fromRow(row)),
  _ => null,
};

Map<String, Object?> showCreatePayload(LocalShow show) => _rowPayload(
  show.rawJson,
  {
    'title': show.title,
    'status': show.status,
    'service': show.service,
    'isArchived': show.isArchived,
  },
  id: show.id,
  profileId: show.profileId,
  updatedAt: show.updatedAt,
);

Map<String, Object?> recommendationCreatePayload(LocalRecommendation rec) =>
    _rowPayload(
      rec.rawJson,
      {'title': rec.title, 'service': rec.service, 'notes': rec.notes},
      id: rec.id,
      profileId: rec.profileId,
      updatedAt: rec.updatedAt,
    );

Map<String, Object?> contactCreatePayload(LocalContact contact) => _rowPayload(
  contact.rawJson,
  {'name': contact.name, 'friendProfileId': contact.friendProfileId},
  id: contact.id,
  profileId: contact.profileId,
  updatedAt: contact.updatedAt,
);

/// Every column is stated: a source's stored payload is whatever its last
/// change carried, which after an update is only the groups it changed.
Map<String, Object?> sourceCreatePayload(LocalSource source) => {
  'id': source.id,
  'profileId': source.profileId,
  'name': source.name,
  'type': source.type,
  'isActive': source.isActive,
  'networkName': source.networkName,
  'aliasForSourceId': source.aliasForSourceId,
  'providedBySourceId': source.providedBySourceId,
  'suspendedAt': source.suspendedAt,
  'detailsVersion': source.detailsVersion,
  'availabilityVersion': source.availabilityVersion,
  'relationshipVersion': source.relationshipVersion,
  'updatedAt': source.updatedAt,
};

Map<String, Object?> _rowPayload(
  String? rawJson,
  Map<String, Object?> fields, {
  required String id,
  required String profileId,
  required int updatedAt,
}) =>
    <String, Object?>{
        ..._decodeRawPayload(rawJson),
        ...fields,
        'id': id,
        'profileId': profileId,
        'updatedAt': updatedAt,
      }
      ..remove('baseVersions')
      ..remove('marks');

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
