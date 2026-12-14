// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../session/session_bootstrap.dart';
import '../tmdb/tmdb_models.dart';
import '../tmdb/tmdb_service.dart';
import 'episode_marks.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';
import 'show_status.dart';
import 'title_identity.dart';

/// Puts back a change of what has been watched.
typedef ProgressUndo = Future<void> Function();

class ShowMutationService {
  ShowMutationService({
    required this.database,
    required this.tmdbService,
    required this.profileIdProvider,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final TmdbService tmdbService;
  final Future<String?> Function() profileIdProvider;
  final Uuid _uuid;

  // Show edits run one at a time and each starts from the stored row, never
  // from the caller's copy. The caller's copy is whatever the list last drew:
  // a second Watched tap that lands before the list redraws would otherwise
  // repeat the first tap's edit, with the same position and base progress
  // version, and the server rejects it as stale. Reading inside the queue
  // also stops two taps from both reading the row before either writes it.
  Future<void> _pendingShowEdit = Future<void>.value();

  Future<T> _serializeShowEdit<T>(Future<T> Function() edit) {
    final result = _pendingShowEdit.then((_) => edit());
    _pendingShowEdit = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<LocalShow> _storedShow(LocalShow show) async {
    return await database.getShow(profileId: show.profileId, id: show.id) ??
        show;
  }

  Future<int> refreshTmdbMetadataForActiveProfile() async {
    if (!await tmdbService.isConfigured()) {
      return 0;
    }

    final activeProfileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final shows = await database.getShows(profileId: activeProfileId);
    final sources = await database.getSources(
      profileId: await SessionBootstrapService.sourceScopeId(
        database,
        activeProfileId,
      ),
    );
    var updatedCount = 0;

    for (final listed in shows) {
      final tmdbId = ShowPayloadHelper.extractTmdbIdFromShow(listed);
      if (tmdbId == null) continue;

      final TmdbShowBundle bundle;
      try {
        bundle = await tmdbService.fetchTitleBundle(
          ShowPayloadHelper.extractMediaTypeFromShow(listed),
          tmdbId,
          currentSeason:
              ShowPayloadHelper.asIntValue(
                ShowPayloadHelper.decodeObjectMap(
                  listed.rawJson,
                )['currentSeason'],
              ) ??
              1,
        );
      } catch (error) {
        // One title TMDB can't answer for keeps its stored details, and the
        // rest still refresh. Anything else stops the refresh.
        if (TmdbServiceException.affectsOnlyThisTitle(error)) continue;
        rethrow;
      }
      // Merged into the show as it is now, not as listed: an edit made while
      // TMDB answered, such as marking an episode watched, is kept. A show
      // deleted meanwhile, or its profile removed from this device, stays
      // gone.
      final show = await database.getShow(
        profileId: listed.profileId,
        id: listed.id,
      );
      if (show == null) continue;
      final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
      final mediaType = ShowPayloadHelper.extractMediaTypeFromShow(show);
      final mergedPayload = ShowPayloadHelper.buildShowPayload(
        id: show.id,
        profileId: show.profileId,
        title:
            ShowPayloadHelper.asStringValue(
              bundle.rawDetails['name'] ?? bundle.rawDetails['title'],
            ) ??
            show.title,
        // A refresh never picks a service: that is the user's choice.
        service: show.service,
        status: show.status,
        isArchived: show.isArchived,
        updatedAt: show.updatedAt,
        existingPayload: existingPayload,
        tmdbBundle: bundle,
        payloadUpdates: {
          // A movie's NEW strip, from its stored and new providers, as the
          // server's refresh records it.
          if (mediaType == MediaType.movie)
            'availableSince': MovieAvailabilityRules.availableSinceAfterRefresh(
              previousTmdbData: ShowPayloadHelper.extractTmdbData(
                existingPayload,
              ),
              nextTmdbData: bundle.rawDetails,
              availableSince: ShowPayloadHelper.asIntValue(
                existingPayload['availableSince'],
              ),
              sources: sources,
              now: DateTime.now().millisecondsSinceEpoch,
              today: MovieAvailabilityRules.todayCalendarDate(),
            ),
        },
      );

      // Still only an update, so nothing deleted is written back.
      final stillHere = await database.updateShowIfPresent(
        LocalShow(
          id: show.id,
          profileId: show.profileId,
          title:
              ShowPayloadHelper.asStringValue(mergedPayload['title']) ??
              show.title,
          status:
              ShowPayloadHelper.asStringValue(mergedPayload['status']) ??
              show.status,
          updatedAt: show.updatedAt,
          service: ShowPayloadHelper.asStringValue(mergedPayload['service']),
          isArchived: show.isArchived,
          rawJson: jsonEncode(mergedPayload),
        ),
      );
      if (stillHere) updatedCount++;
    }

    return updatedCount;
  }

  /// Adds a show and returns its id.
  Future<String> createShow({
    required String title,
    required String? service,
    required String status,
    required MediaType mediaType,
    TmdbShowBundle? tmdbBundle,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
  }) async {
    final profileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final now = DateTime.now().millisecondsSinceEpoch;
    final showId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = ShowPayloadHelper.buildShowPayload(
      id: showId,
      profileId: profileId,
      title: title,
      service: service,
      status: status,
      isArchived: false,
      updatedAt: now,
      existingPayload: const <String, Object?>{},
      tmdbBundle: tmdbBundle,
      payloadUpdates: {'mediaType': mediaType.name, ...payloadUpdates},
    );

    await database.storeLocalEdit(
      show: LocalShow(
        id: showId,
        profileId: profileId,
        title: ShowPayloadHelper.asStringValue(payload['title']) ?? title,
        status: ShowPayloadHelper.asStringValue(payload['status']) ?? status,
        updatedAt: now,
        service: ShowPayloadHelper.asStringValue(payload['service']),
        rawJson: jsonEncode(payload),
      ),
      operations: [
        LocalSyncQueueItem(
          operationId: operationId,
          profileId: profileId,
          entityType: 'show',
          entityId: showId,
          action: 'create',
          payloadJson: jsonEncode(payload),
          createdAt: now,
        ),
      ],
    );
    return showId;
  }

  /// Watched on a card, from the show's stored progress: the episode after
  /// the position moves it there, and an Up Next the position has passed is
  /// marked watched ([watchedChoice]). Returns its undo.
  Future<ProgressUndo?> markWatched(LocalShow show, {required int watchedAt}) {
    return _serializeShowEdit(() async {
      final current = await _storedShow(show);
      final payload = ShowPayloadHelper.decodeObjectMap(current.rawJson);
      // Becoming caught up, or watching a special, changes what is set aside
      // ([ShowPayloadHelper.progressRecord]); the undo puts it back too.
      final acknowledgement = watchedRecord(payload);
      final choice = watchedChoice(payload);
      if (choice != null) {
        final progress = ProgressState.of(payload);
        return _writeProgress(
          current,
          service: current.service,
          status: ShowStatus.watching,
          isArchived: false,
          payloadUpdates: {'lastWatchedAt': watchedAt, ...acknowledgement},
          marks: changedMarks(
            progress.marks,
            applyChoices(progress, [choice]).marks,
          ),
        );
      }
      final progressUpdates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: watchedAt,
      );
      return _writeProgress(
        current,
        service: current.service,
        status:
            ShowPayloadHelper.asStringValue(progressUpdates['status']) ??
            ShowStatus.watching,
        isArchived: false,
        payloadUpdates: {...progressUpdates, ...acknowledgement},
      );
    });
  }

  /// Writes a change of what has been watched: the show's fields and the
  /// episodes whose mark changes with it ([changedMarks]). Returns its undo,
  /// or null when nothing changed.
  Future<ProgressUndo?> updateProgress(
    LocalShow show, {
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
    List<MarkChange> marks = const [],
  }) {
    return _serializeShowEdit(
      () async => _writeProgress(
        await _storedShow(show),
        service: service,
        status: status,
        isArchived: isArchived,
        payloadUpdates: payloadUpdates,
        marks: marks,
      ),
    );
  }

  /// - Watching something (a new position or a watched mark) sets
  ///   `lastWatchedAt`, as the server does, unless the change says it.
  /// - The undo writes back only what the change wrote, `lastWatchedAt`
  ///   included, onto the row as it is when Undo is tapped. Writing the row
  ///   from before wholesale would carry the progress version from before
  ///   the change, which has usually synced by then: the server would refuse
  ///   the move back as stale, and the next sync would put the change back.
  Future<ProgressUndo?> _writeProgress(
    LocalShow current, {
    required String? service,
    required String status,
    required bool isArchived,
    required Map<String, Object?> payloadUpdates,
    List<MarkChange> marks = const [],
  }) async {
    final before = ShowPayloadHelper.decodeObjectMap(current.rawJson);
    final now = DateTime.now().millisecondsSinceEpoch;
    final updates = {...payloadUpdates};
    if (!updates.containsKey('lastWatchedAt') &&
        (ShowPayloadHelper.changesProgress(
              before: before,
              after: {...before, ...updates},
            ) ||
            marks.any((mark) => mark.state == EpisodeMarkState.watched))) {
      updates['lastWatchedAt'] = now;
    }
    final written = await _writeShowUpdate(
      current,
      title: current.title,
      service: service,
      status: status,
      isArchived: isArchived,
      payloadUpdates: updates,
      marks: marks,
      now: now,
    );
    if (!written) return null;
    final restored = restoredMarks(ProgressState.of(before).marks, marks);
    return () => updateProgress(
      current,
      service: current.service,
      status: current.status,
      isArchived: current.isArchived,
      payloadUpdates: {for (final key in updates.keys) key: before[key]},
      marks: restored,
    );
  }

  /// Fields not in [payloadUpdates] come from the stored row, so a stale
  /// [show] cannot write old values back over a newer local edit.
  Future<void> updateShow(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
  }) {
    return _serializeShowEdit(() async {
      await _writeShowUpdate(
        await _storedShow(show),
        title: title,
        service: service,
        status: status,
        isArchived: isArchived,
        payloadUpdates: payloadUpdates,
      );
    });
  }

  /// Stores and queues an edit of [show], with edits of its [marks]. Marks go
  /// in the show's update, so a position the server refuses as stale takes
  /// them with it: moving back clears marks, which would otherwise be lost
  /// with the position where it was. Marks alone (a skip) are queued as their
  /// own `episode_mark` changes, so a delete of the show elsewhere simply
  /// wins, where an edit of the show would be a collision for the user.
  /// Returns whether anything changed.
  Future<bool> _writeShowUpdate(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
    List<MarkChange> marks = const [],
    int? now,
  }) async {
    final at = now ?? DateTime.now().millisecondsSinceEpoch;
    // Archiving sets `lastWatchedAt`, as the web, the server's PATCH and
    // sync do, unless the change says it.
    final updates =
        isArchived &&
            !show.isArchived &&
            !payloadUpdates.containsKey('lastWatchedAt')
        ? {...payloadUpdates, 'lastWatchedAt': at}
        : payloadUpdates;
    final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final payload = ShowPayloadHelper.buildShowPayload(
      id: show.id,
      profileId: show.profileId,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
      updatedAt: at,
      existingPayload: existingPayload,
      payloadUpdates: updates,
    );
    final operation = ShowPayloadHelper.showUpdateOperation(
      before: existingPayload,
      after: payload,
    );
    final dated = datedMarks(
      marks.isEmpty
          ? const []
          : await database.getEpisodeMarks(
              profileId: show.profileId,
              showId: show.id,
            ),
      marks,
      profileId: show.profileId,
      showId: show.id,
      now: at,
    );
    // Nothing the server keeps changed, so there is nothing to save or send.
    if (operation == null && dated.isEmpty) return false;
    if (operation == null) {
      await database.storeLocalEdit(
        marks: dated,
        operations: [
          for (final mark in dated)
            LocalSyncQueueItem(
              operationId: _uuid.v4(),
              profileId: show.profileId,
              entityType: 'episode_mark',
              entityId: mark.id,
              action: 'create',
              payloadJson: jsonEncode(mark.toRow()),
              createdAt: at,
            ),
        ],
      );
      return true;
    }
    // Watch Later carries a version too, but does not move the progress.
    if (operation.containsKey('currentEpisode')) {
      // The server assigns progress versions; this is the one it will give
      // the edit, so the next edit made before a sync builds on it.
      payload['progressVersion'] =
          (ShowPayloadHelper.asIntValue(existingPayload['progressVersion']) ??
              1) +
          1;
    }
    if (dated.isNotEmpty) {
      operation['marks'] = [
        for (final mark in dated)
          {
            'seasonNumber': mark.seasonNumber,
            'episodeNumber': mark.episodeNumber,
            'state': mark.state.name,
            'tmdbEpisodeId': mark.tmdbEpisodeId,
            'updatedAt': mark.updatedAt,
          },
      ];
    }

    await database.storeLocalEdit(
      show: LocalShow(
        id: show.id,
        profileId: show.profileId,
        title: ShowPayloadHelper.asStringValue(payload['title']) ?? title,
        status: ShowPayloadHelper.asStringValue(payload['status']) ?? status,
        updatedAt: at,
        service: ShowPayloadHelper.asStringValue(payload['service']),
        isArchived: isArchived,
        rawJson: jsonEncode(payload),
      ),
      marks: dated,
      operations: [
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: show.profileId,
          entityType: 'show',
          entityId: show.id,
          action: 'update',
          payloadJson: jsonEncode(operation),
          createdAt: at,
        ),
      ],
    );
    return true;
  }

  Future<void> deleteShow(LocalShow show) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await database.transaction(() async {
      await database.deleteEntity(table: 'shows', id: show.id);
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: show.profileId,
          entityType: 'show',
          entityId: show.id,
          action: 'delete',
          payloadJson: jsonEncode({
            'id': show.id,
            'profileId': show.profileId,
            'updatedAt': now,
          }),
          createdAt: now,
        ),
      );
    });
  }
}
