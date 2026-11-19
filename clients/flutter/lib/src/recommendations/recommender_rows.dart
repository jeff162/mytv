// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';

/// The two kinds of row a recommender belongs to.
const recommenderParentKinds = {'show', 'recommendation'};

/// A recommender row's id, derived from what it says rather than random, so
/// two devices that both add Alice to a show make the same row rather than
/// two: the parent plus the friend's id, or the name ignoring case and
/// surrounding spaces when the person is not a friend. The server's
/// `recommenderId` (src/lib/recommenders.ts); both are held to the same ids
/// by test/fixtures/recommender-ids.json.
String recommenderId({
  required String parentKind,
  required String parentId,
  required String? contactId,
  required String name,
}) {
  return contactId != null && contactId.isNotEmpty
      ? '$parentKind:$parentId:contact:$contactId'
      : '$parentKind:$parentId:name:${name.trim().toLowerCase()}';
}

/// Writes recommender rows on this device, each stored and queued for sync
/// as a `recommender` create, so they are recorded offline too. Deletes and
/// renames of a row's parent or friend need nothing here: the database's
/// triggers apply them, as the server's do.
class RecommenderRows {
  RecommenderRows({required this.database, Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Uuid _uuid;

  /// Adds a row unless the parent already has it, by the server's rules
  /// (`insertRecommender` in server/services/recommenders.ts): a row linked
  /// to one of the profile's friends takes the friend's current name, and a
  /// link to anyone else is dropped and [name] kept. The caller checks the
  /// parent exists. [createdAt] is when the person was added, which a
  /// restore takes from the backup; [changedAt], when this device made the
  /// change, dates the queued operation. Returns the row, or null when it
  /// has no name or was already there.
  Future<LocalRecommender?> add({
    required String profileId,
    required String parentKind,
    required String parentId,
    required String? contactId,
    required String name,
    int? createdAt,
    int? changedAt,
    String? id,
  }) async {
    final contact = contactId == null || contactId.isEmpty
        ? null
        : await database.getEntityRow(table: 'contacts', id: contactId);
    final friend = contact != null && contact['profileId'] == profileId
        ? contact
        : null;
    final rowName = ((friend?['name'] as String?) ?? name).trim();
    if (rowName.isEmpty) return null;
    final linkedId = friend?['id'] as String?;
    final now = DateTime.now().millisecondsSinceEpoch;
    final row = LocalRecommender(
      id:
          id ??
          recommenderId(
            parentKind: parentKind,
            parentId: parentId,
            contactId: linkedId,
            name: rowName,
          ),
      profileId: profileId,
      parentKind: parentKind,
      parentId: parentId,
      contactId: linkedId,
      name: rowName,
      createdAt: createdAt ?? now,
    );
    if (!await database.insertRecommender(row)) return null;
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: profileId,
        entityType: 'recommender',
        entityId: row.id,
        action: 'create',
        payloadJson: jsonEncode(row.toRow()),
        createdAt: changedAt ?? now,
      ),
    );
    return row;
  }

  /// Gives the parent [toKind] / [toId] the rows of [fromKind] / [fromId],
  /// for Accept, which carries a recommendation's recommenders to the new
  /// show. Call it before the old parent is deleted, which takes its rows.
  Future<void> copy({
    required String profileId,
    required String fromKind,
    required String fromId,
    required String toKind,
    required String toId,
  }) async {
    final rows = await database.getRecommenders(
      profileId: profileId,
      parentKind: fromKind,
      parentId: fromId,
    );
    for (final row in rows) {
      await add(
        profileId: profileId,
        parentKind: toKind,
        parentId: toId,
        contactId: row.contactId,
        name: row.name,
      );
    }
  }
}
