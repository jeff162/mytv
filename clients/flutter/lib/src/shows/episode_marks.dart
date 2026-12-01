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

/// A position is never in season 0, whose episodes have marks. One from
/// before that (an older device or a backup) says the specials up to it were
/// watched. Returns those marks, or null for any other position, as the
/// server's `specialsWatched` (`src/lib/episodeMarks.ts`).
List<LocalEpisodeMark>? specialsWatched({
  required String profileId,
  required String showId,
  required Object? season,
  required Object? episode,
  required int updatedAt,
}) {
  if (season is! num || season >= 1) return null;
  // More specials than any show has.
  final count = episode is num ? episode.toInt().clamp(0, 1000) : 0;
  return [
    for (var number = 1; number <= count; number++)
      LocalEpisodeMark(
        profileId: profileId,
        showId: showId,
        seasonNumber: 0,
        episodeNumber: number,
        state: EpisodeMarkState.watched,
        updatedAt: updatedAt,
      ),
  ];
}

/// A backup with its season 0 positions converted. A mark it has wins.
Map<String, Object?> withoutSeasonZeroPositions(Map<String, Object?> backup) {
  final shows = backup['shows'];
  if (shows is! List) return backup;
  final marks = <Object?>[
    if (backup['episodeMarks'] case final List<Object?> rows) ...rows,
  ];
  final known = {
    for (final mark in marks.whereType<Map>())
      '${mark['showId']}:${mark['seasonNumber']}:${mark['episodeNumber']}',
  };
  final converted = [
    for (final show in shows)
      () {
        if (show is! Map) return show;
        final updatedAt = show['updatedAt'];
        final watched = specialsWatched(
          profileId: '${show['profileId']}',
          showId: '${show['id']}',
          season: show['currentSeason'],
          episode: show['currentEpisode'],
          updatedAt: updatedAt is int ? updatedAt : 0,
        );
        if (watched == null) return show;
        for (final mark in watched) {
          if (!known.contains(mark.id)) marks.add(mark.toRow());
        }
        return {
          ...show.cast<String, Object?>(),
          'currentSeason': 1,
          'currentEpisode': 0,
        };
      }(),
  ];
  return {...backup, 'shows': converted, 'episodeMarks': marks};
}
