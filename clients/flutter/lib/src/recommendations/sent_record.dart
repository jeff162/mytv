// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';

/// A row of the sent record as the Friends share step reads it.
typedef SentRecord = ({String friendProfileId, int? tmdbId, String title});

/// What identifies a show across profiles.
typedef ShowKey = ({String title, int? tmdbId});

/// Whether two shows are the same show: the same TMDB id, or the same
/// title ignoring case, as the web's `isSameShow` in
/// `src/lib/sentRecord.ts`. Both are held to the same results by
/// `test/fixtures/sent-summary.json`.
bool isSameShow(ShowKey a, ShowKey b) {
  if (a.tmdbId != null && b.tmdbId != null && a.tmdbId == b.tmdbId) {
    return true;
  }
  return a.title.toLowerCase() == b.title.toLowerCase();
}

/// How many of [shows] were sent to the friend before, each show counted
/// once however many times it went.
int countSentToFriend(
  Iterable<ShowKey> shows,
  Iterable<SentRecord> sent,
  String friendProfileId,
) {
  final toFriend = [
    for (final row in sent)
      if (row.friendProfileId == friendProfileId)
        (title: row.title, tmdbId: row.tmdbId),
  ];
  return shows
      .where((show) => toFriend.any((row) => isSameShow(row, show)))
      .length;
}

/// The line under a tagged friend, or null when none of the picked shows
/// went to them before, in the web's wording (`sentSummary`).
String? sentSummary(String friendName, int sentCount, int total) {
  if (sentCount == 0) return null;
  if (sentCount >= total) {
    return '$friendName already got all of these from you';
  }
  return '$sentCount of $total already sent to $friendName';
}

/// Writes the sent record on this device, so a Friends share is remembered
/// offline too. Each row is stored and queued for sync as a `sent` create.
class SentRecordService {
  SentRecordService({required this.database, Uuid? uuid})
    : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Uuid _uuid;

  /// Records one row per show per friend. Returns the rows.
  Future<List<LocalSentRecommendation>> recordSent({
    required String profileId,
    required Iterable<ShowKey> shows,
    required Iterable<String> friendProfileIds,
  }) async {
    final sentAt = DateTime.now().millisecondsSinceEpoch;
    final rows = <LocalSentRecommendation>[];
    for (final friendProfileId in friendProfileIds.toSet()) {
      for (final show in shows) {
        final row = LocalSentRecommendation(
          id: _uuid.v4(),
          profileId: profileId,
          friendProfileId: friendProfileId,
          title: show.title,
          sentAt: sentAt,
          tmdbId: show.tmdbId,
        );
        await database.insertSentRecommendation(row);
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: _uuid.v4(),
            profileId: profileId,
            entityType: 'sent',
            entityId: row.id,
            action: 'create',
            payloadJson: jsonEncode(row.toRow()),
            createdAt: sentAt,
          ),
        );
        rows.add(row);
      }
    }
    return rows;
  }
}
