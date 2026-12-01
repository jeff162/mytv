// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../tmdb/tmdb_models.dart';
import '../tmdb/tmdb_service.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';
import 'title_identity.dart';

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
    final sources = await database.getSources(profileId: activeProfileId);
    var updatedCount = 0;

    for (final show in shows) {
      final tmdbId = ShowPayloadHelper.extractTmdbIdFromShow(show);
      if (tmdbId == null) continue;

      final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
      final TmdbShowBundle bundle;
      try {
        bundle = await tmdbService.fetchTitleBundle(
          ShowPayloadHelper.extractMediaTypeFromShow(show),
          tmdbId,
          currentSeason:
              ShowPayloadHelper.asIntValue(existingPayload['currentSeason']) ??
              1,
        );
      } catch (error) {
        // One title TMDB can't answer for keeps its stored details, and the
        // rest still refresh. Anything else stops the refresh.
        if (TmdbServiceException.affectsOnlyThisTitle(error)) continue;
        rethrow;
      }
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

      await database.upsertShow(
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
      updatedCount++;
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

    await database.upsertShow(
      LocalShow(
        id: showId,
        profileId: profileId,
        title: ShowPayloadHelper.asStringValue(payload['title']) ?? title,
        status: ShowPayloadHelper.asStringValue(payload['status']) ?? status,
        updatedAt: now,
        service: ShowPayloadHelper.asStringValue(payload['service']),
        rawJson: jsonEncode(payload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: operationId,
        profileId: profileId,
        entityType: 'show',
        entityId: showId,
        action: 'create',
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
    return showId;
  }

  /// Reverses a Watched click by writing the pre-click progress onto the
  /// show's current row, like the web's `updateShow(id, snapshot)`.
  ///
  /// It must not write [previousShow] back wholesale: that copy carries the
  /// progress version from before the click, and by the time the user taps
  /// Undo the Watched change has usually synced. The server would then see a
  /// backwards move with a stale base version and reject it, and the next
  /// sync would quietly put the watched progress back. Building on the
  /// current row bases the undo on the version the server now holds.
  Future<void> undoWatchedProgress(LocalShow previousShow) {
    return _serializeShowEdit(() async {
      final current = await _storedShow(previousShow);
      final previous = ShowPayloadHelper.decodeObjectMap(previousShow.rawJson);
      await _writeShowUpdate(
        current,
        title: current.title,
        service: current.service,
        status: previousShow.status,
        isArchived: previousShow.isArchived,
        payloadUpdates: {
          'currentSeason': ShowPayloadHelper.asIntValue(
            previous['currentSeason'],
          ),
          'currentEpisode': ShowPayloadHelper.asIntValue(
            previous['currentEpisode'],
          ),
          'lastWatchedAt': ShowPayloadHelper.asIntValue(
            previous['lastWatchedAt'],
          ),
        },
      );
    });
  }

  /// Advances the show one episode from its stored progress and returns the
  /// row as it was before, which is what an undo restores.
  Future<LocalShow> markWatched(LocalShow show, {required int watchedAt}) {
    return _serializeShowEdit(() async {
      final current = await _storedShow(show);
      final progressUpdates = ShowPayloadHelper.watchedProgressUpdates(
        ShowPayloadHelper.decodeObjectMap(current.rawJson),
        watchedAt: watchedAt,
      );
      await _writeShowUpdate(
        current,
        title: current.title,
        service: current.service,
        status:
            ShowPayloadHelper.asStringValue(progressUpdates['status']) ??
            'watching',
        isArchived: false,
        payloadUpdates: progressUpdates,
      );
      return current;
    });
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

  Future<void> _writeShowUpdate(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final payload = ShowPayloadHelper.buildShowPayload(
      id: show.id,
      profileId: show.profileId,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
      updatedAt: now,
      existingPayload: existingPayload,
      payloadUpdates: payloadUpdates,
    );
    final operation = ShowPayloadHelper.showUpdateOperation(
      before: existingPayload,
      after: payload,
    );
    // Nothing the server keeps changed, so there is nothing to save or send.
    if (operation == null) return;
    // Watch Later carries a version too, but does not move the progress.
    if (operation.containsKey('currentEpisode')) {
      // The server assigns progress versions; this is the one it will give
      // the edit, so the next edit made before a sync builds on it.
      payload['progressVersion'] =
          (ShowPayloadHelper.asIntValue(existingPayload['progressVersion']) ??
              1) +
          1;
    }

    await database.upsertShow(
      LocalShow(
        id: show.id,
        profileId: show.profileId,
        title: ShowPayloadHelper.asStringValue(payload['title']) ?? title,
        status: ShowPayloadHelper.asStringValue(payload['status']) ?? status,
        updatedAt: now,
        service: ShowPayloadHelper.asStringValue(payload['service']),
        isArchived: isArchived,
        rawJson: jsonEncode(payload),
      ),
    );

    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: show.profileId,
        entityType: 'show',
        entityId: show.id,
        action: 'update',
        payloadJson: jsonEncode(operation),
        createdAt: now,
      ),
    );
  }

  Future<void> deleteShow(LocalShow show) async {
    final now = DateTime.now().millisecondsSinceEpoch;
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
  }
}
