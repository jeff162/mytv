// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';

/// Writes episode marks on this device, each stored and queued for sync as an
/// `episode_mark` create. A show's delete takes its marks in the database, as
/// on the server, so it needs nothing here.
class EpisodeMarks {
  EpisodeMarks({required this.database, Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Uuid _uuid;

  /// Stores [mark] unless an edit of it as new is stored, and queues it.
  /// [changedAt] dates the queued operation, for a restore, whose marks keep
  /// the backup's time. The caller checks the show exists. Returns whether it
  /// was stored.
  Future<bool> store(LocalEpisodeMark mark, {int? changedAt}) async {
    if (!await database.storeEpisodeMark(mark, orEqual: false)) return false;
    await _enqueue(mark, changedAt ?? mark.updatedAt);
    return true;
  }

  /// Queues a show's marks again, for a server that lost them with the show.
  /// [at] is after the show's own create, which they need.
  Future<void> requeueForShow({
    required String profileId,
    required String showId,
    required int at,
  }) async {
    final marks = await database.getEpisodeMarks(
      profileId: profileId,
      showId: showId,
    );
    for (final mark in marks) {
      await _enqueue(mark, at);
    }
  }

  Future<void> _enqueue(LocalEpisodeMark mark, int at) {
    return database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: mark.profileId,
        entityType: 'episode_mark',
        entityId: mark.id,
        action: 'create',
        payloadJson: jsonEncode(mark.toRow()),
        createdAt: at,
      ),
    );
  }
}
