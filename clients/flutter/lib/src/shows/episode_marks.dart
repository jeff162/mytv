// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import 'show_payload_helper.dart';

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
  Future<bool> store(LocalEpisodeMark mark, {int? changedAt}) =>
      database.transaction(() async {
        if (!await database.storeEpisodeMark(mark, orEqual: false)) {
          return false;
        }
        await _enqueue(mark, changedAt ?? mark.updatedAt);
        return true;
      });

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

// --- Choices ---
// What the user can say about a show's episodes, and what each does to the
// position and the marks, as the web's `episodeMarks.ts`, held to it by
// `test/fixtures/episode-choices.json`.
// - upTo: watched up to here. The position moves here, and no `unwatched`
//   mark it covers stands. Moving back also clears the `watched` marks after
//   it, since the user is watching those again. Skips stay, except on the
//   episode chosen.
// - caughtUp: the same to the latest aired episode, which the user did not
//   choose, so a skip on it stays too.
// - watched, skip, notWatched: this episode alone. The position stays.
//
// Update Progress collects choices and applies them on Save ([addChoice]), so
// a position the user passed through on the way has no effect.

enum EpisodeChoiceKind { upTo, caughtUp, watched, skip, notWatched }

class EpisodeChoice {
  const EpisodeChoice(
    this.kind, {
    required this.season,
    required this.episode,
    this.tmdbEpisodeId,
  });

  final EpisodeChoiceKind kind;
  final int season;
  final int episode;
  final int? tmdbEpisodeId;

  bool get movesPosition =>
      kind == EpisodeChoiceKind.upTo || kind == EpisodeChoiceKind.caughtUp;
}

/// A mark as choices make it. It is dated when it is written ([datedMarks]).
typedef MarkChange = ({
  int season,
  int episode,
  EpisodeMarkState state,
  int? tmdbEpisodeId,
});

/// A show's position and every mark it has, specials and cleared ones too.
class ProgressState {
  const ProgressState({
    required this.currentSeason,
    required this.currentEpisode,
    this.marks = const [],
  });

  /// Read from a show's payload, which carries its marks
  /// (`LocalDatabase.getShows`).
  factory ProgressState.of(Map<String, Object?> payload) {
    final rows = payload['marks'];
    return ProgressState(
      currentSeason:
          ShowPayloadHelper.asIntValue(payload['currentSeason']) ?? 1,
      currentEpisode:
          ShowPayloadHelper.asIntValue(payload['currentEpisode']) ?? 0,
      marks: [
        if (rows is List)
          for (final row in rows.whereType<Map>())
            if (LocalEpisodeMark.read(
                  row.cast<String, Object?>(),
                  profileId: '',
                  // Only the episode and its state are read.
                  showId: 'show',
                )
                case final mark?)
              (
                season: mark.seasonNumber,
                episode: mark.episodeNumber,
                state: mark.state,
                tmdbEpisodeId: mark.tmdbEpisodeId,
              ),
      ],
    );
  }

  final int currentSeason;
  final int currentEpisode;
  final List<MarkChange> marks;

  bool isPast(int season, int episode) => ShowPayloadHelper.isPastPosition(
    season,
    episode,
    currentSeason: currentSeason,
    currentEpisode: currentEpisode,
  );
}

/// An episode's state in Update Progress: a special's too, which no position
/// decides.
EpisodeMarkState shownEpisodeState(
  ProgressState show,
  int season,
  int episode,
) {
  final mark = _findMark(show.marks, season, episode);
  if (mark != null && mark.state != EpisodeMarkState.cleared) {
    return mark.state;
  }
  return season > 0 && !show.isPast(season, episode)
      ? EpisodeMarkState.watched
      : EpisodeMarkState.unwatched;
}

/// Adds a choice to those made, where only the last position counts.
List<EpisodeChoice> addChoice(
  List<EpisodeChoice> choices,
  EpisodeChoice choice,
) => [
  ...choice.movesPosition
      ? choices.where((made) => !made.movesPosition)
      : choices,
  choice,
];

ProgressState applyChoices(ProgressState show, List<EpisodeChoice> choices) =>
    choices.fold(show, _applyChoice);

ProgressState _applyChoice(ProgressState show, EpisodeChoice choice) {
  final EpisodeChoice(:season, :episode) = choice;
  if (choice.movesPosition) {
    final moved = ProgressState(currentSeason: season, currentEpisode: episode);
    final back = moved.isPast(show.currentSeason, show.currentEpisode);
    return ProgressState(
      currentSeason: season,
      currentEpisode: episode,
      marks: [
        for (final mark in show.marks)
          if (mark.season >= 1 &&
              ((choice.kind == EpisodeChoiceKind.upTo &&
                      mark.season == season &&
                      mark.episode == episode) ||
                  (!moved.isPast(mark.season, mark.episode) &&
                      mark.state == EpisodeMarkState.unwatched) ||
                  (moved.isPast(mark.season, mark.episode) &&
                      back &&
                      mark.state == EpisodeMarkState.watched)))
            (
              season: mark.season,
              episode: mark.episode,
              state: EpisodeMarkState.cleared,
              tmdbEpisodeId: mark.tmdbEpisodeId,
            )
          else
            mark,
      ],
    );
  }
  return switch (choice.kind) {
    EpisodeChoiceKind.watched => _withMark(
      show,
      choice,
      EpisodeMarkState.watched,
    ),
    EpisodeChoiceKind.skip => _withMark(show, choice, EpisodeMarkState.skipped),
    // An `unwatched` mark past the position would still stand once it moved
    // on.
    _ => _withMark(
      show,
      choice,
      season < 1 || show.isPast(season, episode)
          ? EpisodeMarkState.cleared
          : EpisodeMarkState.unwatched,
    ),
  };
}

ProgressState _withMark(
  ProgressState show,
  EpisodeChoice choice,
  EpisodeMarkState state,
) {
  final existing = _findMark(show.marks, choice.season, choice.episode);
  if (existing == null && state == EpisodeMarkState.cleared) return show;
  return ProgressState(
    currentSeason: show.currentSeason,
    currentEpisode: show.currentEpisode,
    marks: [
      for (final mark in show.marks)
        if (mark != existing) mark,
      (
        season: choice.season,
        episode: choice.episode,
        state: state,
        tmdbEpisodeId: choice.tmdbEpisodeId ?? existing?.tmdbEpisodeId,
      ),
    ],
  );
}

/// The marks of [after] that differ from [before], to be written.
List<MarkChange> changedMarks(
  List<MarkChange> before,
  List<MarkChange> after,
) => [
  for (final mark in after)
    if ((_findMark(before, mark.season, mark.episode)?.state ??
            EpisodeMarkState.cleared) !=
        mark.state)
      mark,
];

/// What puts the episodes of [changes] back to how [before] had them.
List<MarkChange> restoredMarks(
  List<MarkChange> before,
  List<MarkChange> changes,
) => [
  for (final change in changes)
    (
      season: change.season,
      episode: change.episode,
      state:
          _findMark(before, change.season, change.episode)?.state ??
          EpisodeMarkState.cleared,
      tmdbEpisodeId: change.tmdbEpisodeId,
    ),
];

/// Dates edits made at [now]. Each is after the edit it replaces, because the
/// clock can step back and the newest edit wins.
List<LocalEpisodeMark> datedMarks(
  List<LocalEpisodeMark> stored,
  List<MarkChange> changes, {
  required String profileId,
  required String showId,
  required int now,
}) => [
  for (final change in changes)
    LocalEpisodeMark(
      profileId: profileId,
      showId: showId,
      seasonNumber: change.season,
      episodeNumber: change.episode,
      state: change.state,
      tmdbEpisodeId: change.tmdbEpisodeId,
      updatedAt: max(
        now,
        (stored
                    .where(
                      (mark) =>
                          mark.seasonNumber == change.season &&
                          mark.episodeNumber == change.episode,
                    )
                    .firstOrNull
                    ?.updatedAt ??
                -1) +
            1,
      ),
    ),
];

/// What Watched marks: an Up Next the position has passed, which is watched
/// without moving it, as the web's `getWatchedChoice`. Null when Watched moves
/// the position instead ([ShowPayloadHelper.watchedProgressUpdates]).
EpisodeChoice? watchedChoice(Map<String, Object?> payload) {
  final next = ShowPayloadHelper.nextWatchableEpisode(payload);
  if (next == null ||
      ProgressState.of(payload).isPast(next.season, next.episode)) {
    return null;
  }
  return EpisodeChoice(
    EpisodeChoiceKind.watched,
    season: next.season,
    episode: next.episode,
    tmdbEpisodeId: ShowPayloadHelper.storedEpisodeId(
      ShowPayloadHelper.extractTmdbData(payload),
      next.season,
      next.episode,
    ),
  );
}

/// What Watched on a card writes to the specials' record, given what it
/// watches ([watchedChoice], [ShowPayloadHelper.watchedProgressUpdates]), as
/// the web's `getWatchedRecord`: only the fields that change.
Map<String, Object?> watchedRecord(Map<String, Object?> payload) {
  final choice = watchedChoice(payload);
  if (choice == null) {
    return ShowPayloadHelper.progressRecord(
      {
        ...payload,
        ...ShowPayloadHelper.watchedProgressUpdates(payload, watchedAt: 0),
      },
      watched: true,
      watchedSpecial: false,
      caughtUp: false,
    );
  }
  final rows = payload['marks'];
  bool chosen(Map<dynamic, dynamic> row) =>
      ShowPayloadHelper.asIntValue(row['seasonNumber']) == choice.season &&
      ShowPayloadHelper.asIntValue(row['episodeNumber']) == choice.episode;
  return ShowPayloadHelper.progressRecord(
    {
      ...payload,
      'marks': [
        if (rows is List)
          for (final row in rows.whereType<Map>())
            if (!chosen(row)) row,
        {
          'seasonNumber': choice.season,
          'episodeNumber': choice.episode,
          'state': EpisodeMarkState.watched.name,
        },
      ],
    },
    watched: true,
    watchedSpecial: choice.season == 0,
    caughtUp: false,
  );
}

MarkChange? _findMark(List<MarkChange> marks, int season, int episode) => marks
    .where((mark) => mark.season == season && mark.episode == episode)
    .firstOrNull;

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
