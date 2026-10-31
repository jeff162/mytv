// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../tmdb/tmdb_models.dart';
import '../tmdb/tmdb_service.dart';
import 'show_payload_helper.dart';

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

  Future<int> refreshTmdbMetadataForActiveProfile() async {
    if (!await tmdbService.isConfigured()) {
      return 0;
    }

    final activeProfileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final shows = await database.getShows(profileId: activeProfileId);
    var updatedCount = 0;

    for (final show in shows) {
      final tmdbId = ShowPayloadHelper.extractTmdbIdFromShow(show);
      if (tmdbId == null) {
        continue;
      }

      final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
      final bundle = await tmdbService.fetchShowBundle(
        tmdbId,
        currentSeason:
            ShowPayloadHelper.asIntValue(existingPayload['currentSeason']) ?? 1,
      );
      final mergedPayload = ShowPayloadHelper.buildShowPayload(
        id: show.id,
        profileId: show.profileId,
        title:
            ShowPayloadHelper.asStringValue(bundle.rawDetails['name']) ??
            show.title,
        service: show.service ?? bundle.suggestedService,
        status: show.status,
        isArchived: show.isArchived,
        updatedAt: show.updatedAt,
        existingPayload: existingPayload,
        tmdbBundle: bundle,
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

  Future<void> createShow({
    required String title,
    required String? service,
    required String status,
    TmdbShowBundle? tmdbBundle,
  }) async {
    final profileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final now = DateTime.now().toUtc().toIso8601String();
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
  Future<void> undoWatchedProgress(LocalShow previousShow) async {
    final current =
        await database.getShow(
          profileId: previousShow.profileId,
          id: previousShow.id,
        ) ??
        previousShow;
    final previous = ShowPayloadHelper.decodeObjectMap(previousShow.rawJson);
    await updateShow(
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
        'lastWatchedAt': ShowPayloadHelper.asStringValue(
          previous['lastWatchedAt'],
        ),
      },
    );
  }

  Future<void> updateShow(
    LocalShow show, {
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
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
    final changesProgress =
        payloadUpdates.containsKey('currentSeason') ||
        payloadUpdates.containsKey('currentEpisode');
    if (changesProgress) {
      final baseProgressVersion =
          ShowPayloadHelper.asIntValue(existingPayload['progressVersion']) ?? 1;
      payload['baseVersions'] = {
        ...((payload['baseVersions'] as Map?)?.cast<String, Object?>() ??
            const <String, Object?>{}),
        'progress': baseProgressVersion,
      };
      payload['progressVersion'] = baseProgressVersion + 1;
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
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }

  Future<void> deleteShow(LocalShow show) async {
    final now = DateTime.now().toUtc().toIso8601String();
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
