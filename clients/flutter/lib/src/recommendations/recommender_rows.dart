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

/// A person in a "Recommended by" list: a friend, or a name as text.
typedef RecommenderEntry = ({String? contactId, String name});

/// The friend a name means: the one friend with that name, ignoring case
/// and surrounding spaces, or null when none or several have it, so a name
/// several friends share stays text rather than being guessed. Used where a
/// name arrives without anyone choosing the friend: Import as
/// Recommendations. The server's `matchFriendByName`.
T? matchFriendByName<T>(
  String name,
  Iterable<T> contacts,
  String Function(T contact) nameOf,
) {
  final key = name.trim().toLowerCase();
  final matches = [
    for (final contact in contacts)
      if (nameOf(contact).trim().toLowerCase() == key) contact,
  ];
  return matches.length == 1 ? matches.single : null;
}

/// The text rows named [name], ignoring case and surrounding spaces, other
/// than those of [excludeKind] / [excludeId]: what adding a friend of that
/// name offers to link.
List<LocalRecommender> textRecommendersNamed(
  Iterable<LocalRecommender> rows,
  String name, {
  String? excludeKind,
  String? excludeId,
}) {
  final key = name.trim().toLowerCase();
  return [
    for (final row in rows)
      if (row.contactId == null &&
          row.name.trim().toLowerCase() == key &&
          !(row.parentKind == excludeKind && row.parentId == excludeId))
        row,
  ];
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
    return database.transaction(() async {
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
    });
  }

  /// Queues a parent's rows again, for a server that lost them with the
  /// parent. [at] is after the parent's own create, and after that of any
  /// friend they link to, or the server would drop the row or its link.
  Future<void> requeueForParent({
    required String profileId,
    required String parentKind,
    required String parentId,
    required int at,
  }) async {
    final rows = await database.getRecommenders(
      profileId: profileId,
      parentKind: parentKind,
      parentId: parentId,
    );
    for (final row in rows) {
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: profileId,
          entityType: 'recommender',
          entityId: row.id,
          action: 'create',
          payloadJson: jsonEncode(row.toRow()),
          createdAt: at,
        ),
      );
    }
  }

  /// Removes [row] and queues the delete.
  Future<void> remove(LocalRecommender row, {int? changedAt}) async {
    final now = changedAt ?? DateTime.now().millisecondsSinceEpoch;
    await database.transaction(() async {
      await database.deleteEntity(table: 'recommenders', id: row.id);
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: row.profileId,
          entityType: 'recommender',
          entityId: row.id,
          action: 'delete',
          payloadJson: jsonEncode({'id': row.id, 'profileId': row.profileId}),
          createdAt: now,
        ),
      );
    });
  }

  /// Makes a parent's rows the people in [entries], as the "Recommended
  /// by" field saves them: rows no longer listed are removed and new ones
  /// added, each queued, and a row listed again is left alone. The server's
  /// `setRecommenders`.
  Future<void> setFor({
    required String profileId,
    required String parentKind,
    required String parentId,
    required List<RecommenderEntry> entries,
  }) async {
    final wanted = <String, RecommenderEntry>{};
    for (final entry in entries) {
      final resolved = await _resolve(profileId, entry);
      if (resolved == null) continue;
      wanted[recommenderId(
            parentKind: parentKind,
            parentId: parentId,
            contactId: resolved.contactId,
            name: resolved.name,
          )] =
          resolved;
    }
    await database.transaction(() async {
      final current = await database.getRecommenders(
        profileId: profileId,
        parentKind: parentKind,
        parentId: parentId,
      );
      for (final row in current) {
        if (wanted.remove(row.id) == null) await remove(row);
      }
      for (final entry in wanted.values) {
        await add(
          profileId: profileId,
          parentKind: parentKind,
          parentId: parentId,
          contactId: entry.contactId,
          name: entry.name,
        );
      }
    });
  }

  /// Links [rows] to the friend [contactId], or with null keeps each as the
  /// name it shows, for "Link to a friend…", "Unlink from friend" and the list of
  /// shows offered when a friend is added. A row's id says who it is, so a
  /// changed row is removed and added again under its new id. The server's
  /// `relinkRecommenders`.
  Future<void> relink(List<LocalRecommender> rows, String? contactId) async {
    for (final row in rows) {
      final resolved = await _resolve(row.profileId, (
        contactId: contactId,
        name: row.name,
      ));
      if (resolved == null ||
          (contactId != null && resolved.contactId == null)) {
        continue;
      }
      final newId = recommenderId(
        parentKind: row.parentKind,
        parentId: row.parentId,
        contactId: resolved.contactId,
        name: resolved.name,
      );
      if (newId == row.id) continue;
      final now = DateTime.now().millisecondsSinceEpoch;
      await database.transaction(() async {
        await remove(row, changedAt: now);
        // After the remove, so a row going back to an id it had before is
        // newer than the remove the server recorded.
        await add(
          profileId: row.profileId,
          parentKind: row.parentKind,
          parentId: row.parentId,
          contactId: resolved.contactId,
          name: resolved.name,
          changedAt: now + 1,
        );
      });
    }
  }

  /// [entry] as it would be stored: linked only to one of the profile's
  /// friends, under the friend's current name.
  Future<RecommenderEntry?> _resolve(
    String profileId,
    RecommenderEntry entry,
  ) async {
    final contactId = entry.contactId;
    final contact = contactId == null || contactId.isEmpty
        ? null
        : await database.getEntityRow(table: 'contacts', id: contactId);
    final friend = contact != null && contact['profileId'] == profileId
        ? contact
        : null;
    final name = ((friend?['name'] as String?) ?? entry.name).trim();
    if (name.isEmpty) return null;
    return (contactId: friend?['id'] as String?, name: name);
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
    await database.transaction(() async {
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
    });
  }
}
