// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../local/title_details.dart';
import '../shows/fetched_titles.dart';
import '../shows/show_payload_helper.dart';
import '../shows/show_status.dart';
import '../shows/title_identity.dart';
import '../sources/source_helper.dart';
import '../tmdb/tmdb_models.dart';
import 'recommender_rows.dart';

class RecommendationMutationService {
  RecommendationMutationService({
    required this.database,
    required this.profileIdProvider,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Future<String?> Function() profileIdProvider;
  final Uuid _uuid;
  late final RecommenderRows _recommenders = RecommenderRows(
    database: database,
    uuid: _uuid,
  );

  /// Adds a recommendation from [recommenders] and returns its id.
  Future<String> createRecommendation({
    required String title,
    required String? service,
    required String? notes,
    required MediaType mediaType,
    List<RecommenderEntry> recommenders = const [],
    int? tmdbId,
    String? posterUrl,
  }) async {
    final profileId = await profileIdProvider() ?? 'flutter-demo-profile';
    return database.transaction(() async {
      final id = await _insertRecommendation(
        profileId: profileId,
        title: title,
        service: service,
        notes: notes,
        mediaType: mediaType,
        tmdbId: tmdbId,
        posterUrl: posterUrl,
      );
      await _recommenders.setFor(
        profileId: profileId,
        parentKind: 'recommendation',
        parentId: id,
        entries: recommenders,
      );
      return id;
    });
  }

  Future<String> _insertRecommendation({
    required String profileId,
    required String title,
    required String? service,
    required String? notes,
    required MediaType mediaType,
    int? tmdbId,
    String? posterUrl,
    Map<String, Object?>? tmdbData,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final recommendationId = _uuid.v4();
    final payload = <String, Object?>{
      'id': recommendationId,
      'profileId': profileId,
      'title': title,
      'service': service,
      'notes': notes,
      'mediaType': mediaType.name,
      'tmdbId': ?tmdbId,
      'posterUrl': ?posterUrl,
      'tmdbData': ?tmdbData,
      'updatedAt': now,
    };

    await database.transaction(() async {
      await database.upsertRecommendation(
        LocalRecommendation(
          id: recommendationId,
          profileId: profileId,
          title: title,
          updatedAt: now,
          service: service,
          notes: notes,
          rawJson: jsonEncode(payload),
        ),
      );
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: profileId,
          entityType: 'recommendation',
          entityId: recommendationId,
          action: 'create',
          payloadJson: jsonEncode(payload),
          createdAt: now,
        ),
      );
    });
    return recommendationId;
  }

  /// Makes a recommendation entered by hand the TMDB title [bundle] is.
  /// Returns its undo, or null when the recommendation is gone.
  Future<Future<void> Function()?> matchTitle(
    LocalRecommendation drawn,
    TmdbShowBundle bundle,
  ) => database.transaction(() async {
    final before = await _retitle(
      drawn,
      title: bundle.title ?? drawn.title,
      tmdbId: bundle.tmdbId,
    );
    if (before == null) return null;
    await storeFetchedDetails(
      database,
      mediaType: ShowPayloadHelper.mediaTypeOf(
        ShowPayloadHelper.decodeObjectMap(before.rawJson),
      ),
      tmdbId: bundle.tmdbId,
      details: bundle.rawDetails,
      posterUrl: bundle.posterUrl,
    );
    return () => _retitle(before, title: before.title, tmdbId: null);
  });

  /// Gives the stored recommendation another title, and returns it as it was
  /// or null when it is gone.
  Future<LocalRecommendation?> _retitle(
    LocalRecommendation drawn, {
    required String title,
    required int? tmdbId,
  }) => database.transaction(() async {
    final current = await database.getRecommendation(
      profileId: drawn.profileId,
      id: drawn.id,
    );
    if (current == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final changes = {'title': title, 'tmdbId': tmdbId, 'updatedAt': now};
    final payload = ShowPayloadHelper.decodeObjectMap(current.rawJson)
      // The other title's.
      ..removeWhere((key, _) => titleFields.contains(key))
      ..addAll(changes);
    await database.upsertRecommendation(
      LocalRecommendation(
        id: current.id,
        profileId: current.profileId,
        title: title,
        updatedAt: now,
        service: current.service,
        notes: current.notes,
        rawJson: jsonEncode(payload),
      ),
    );
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: _uuid.v4(),
        profileId: current.profileId,
        entityType: 'recommendation',
        entityId: current.id,
        action: 'update',
        payloadJson: jsonEncode({
          'id': current.id,
          'profileId': current.profileId,
          ...changes,
        }),
        createdAt: now,
      ),
    );
    return current;
  });

  Future<void> deleteRecommendation(LocalRecommendation recommendation) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await database.transaction(() async {
      await database.deleteEntity(
        table: 'recommendations',
        id: recommendation.id,
      );
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: recommendation.profileId,
          entityType: 'recommendation',
          entityId: recommendation.id,
          action: 'delete',
          payloadJson: jsonEncode({
            'id': recommendation.id,
            'profileId': recommendation.profileId,
            'updatedAt': now,
          }),
          createdAt: now,
        ),
      );
    });
  }

  /// Turns a recommendation into a Want to Watch show and deletes the
  /// recommendation, like the server's `POST /api/recommendations/:id/accept`:
  ///
  /// - The show keeps the recommendation's title, media type, TMDB id and
  ///   poster, and takes the rest of its TMDB data from [tmdbBundle].
  ///   Without a bundle (offline, or no TMDB key) it starts from the
  ///   recommendation's stored details, and the scheduled TMDB refresh adds
  ///   episode dates and providers later.
  /// - Its notes become the show's notes, and its recommender rows are
  ///   copied to the show.
  ///
  /// - Its service is [service], the source the caller picked it will be
  ///   watched on (`SourceHelper.recommendationServices`), or none. The
  ///   recommendation's own service is where the recommender watches it, so
  ///   it is never copied, and nothing is added to Sources. A movie has no
  ///   service.
  ///
  /// The recommendation accepted is the stored one, not the caller's copy,
  /// so a change pulled since the list drew it is kept. Returns the new show
  /// and the recommendation as accepted, so the caller can undo; null when
  /// the recommendation is gone, deleted or accepted on another device
  /// meanwhile, as the server refuses it then.
  Future<({LocalShow show, LocalRecommendation accepted})?>
  acceptRecommendation(
    LocalRecommendation drawn, {
    required String? service,
    TmdbShowBundle? tmdbBundle,
  }) => database.transaction(() async {
    final recommendation = await database.getRecommendation(
      profileId: drawn.profileId,
      id: drawn.id,
    );
    if (recommendation == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final showId = _uuid.v4();
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    final mediaType = ShowPayloadHelper.mediaTypeOf(raw);
    final showService = mediaType == MediaType.movie
        ? null
        : SourceHelper.normalizeOptionalValue(service);
    final tmdbId = ShowPayloadHelper.asIntValue(raw['tmdbId']);
    final posterUrl = ShowPayloadHelper.asStringValue(raw['posterUrl']);
    final notes = recommendation.notes;
    final storedDetails = recommendation.tmdbData;
    final bundle =
        tmdbBundle ??
        (tmdbId != null && storedDetails != null
            ? TmdbShowBundle(
                tmdbId: tmdbId,
                rawDetails: storedDetails,
                posterUrl: posterUrl,
              )
            : null);

    final showPayload = ShowPayloadHelper.buildShowPayload(
      id: showId,
      profileId: recommendation.profileId,
      title: recommendation.title,
      service: showService,
      status: ShowStatus.wantToWatch,
      isArchived: false,
      updatedAt: now,
      existingPayload: const <String, Object?>{},
      tmdbBundle: bundle,
      payloadUpdates: {
        'mediaType': mediaType.name,
        'tmdbId': ?tmdbId,
        'posterUrl': ?posterUrl,
        if (notes != null && notes.trim().isNotEmpty) 'comments': notes,
      },
    );
    final show = LocalShow(
      id: showId,
      profileId: recommendation.profileId,
      title: recommendation.title,
      status: ShowStatus.wantToWatch,
      updatedAt: now,
      service: showService,
      rawJson: jsonEncode(showPayload),
    );

    await database.storeLocalEdit(
      show: show,
      operations: [
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: recommendation.profileId,
          entityType: 'show',
          entityId: showId,
          action: 'create',
          payloadJson: jsonEncode(showPayload),
          createdAt: now,
        ),
      ],
    );
    if (tmdbBundle != null) {
      await storeFetchedDetails(
        database,
        mediaType: mediaType,
        tmdbId: tmdbBundle.tmdbId,
        details: tmdbBundle.rawDetails,
        posterUrl: tmdbBundle.posterUrl,
        addedShowId: showId,
      );
    }
    // After the show's create, so the server has the show when its rows
    // arrive, and before the delete, which takes the recommendation's.
    await _recommenders.copy(
      profileId: recommendation.profileId,
      fromKind: 'recommendation',
      fromId: recommendation.id,
      toKind: 'show',
      toId: showId,
    );
    await deleteRecommendation(recommendation);
    return (show: show, accepted: recommendation);
  });

  /// Puts back a deleted recommendation with [recommenders], for undoing
  /// Accept. It gets a new id, as on the web, because the server refuses a
  /// create for an id it has already seen deleted.
  Future<void> restoreRecommendation(
    LocalRecommendation recommendation, {
    List<RecommenderEntry> recommenders = const [],
  }) async {
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    await database.transaction(() async {
      final id = await _insertRecommendation(
        profileId: recommendation.profileId,
        title: recommendation.title,
        service: recommendation.service,
        notes: recommendation.notes,
        mediaType: ShowPayloadHelper.mediaTypeOf(raw),
        tmdbId: ShowPayloadHelper.asIntValue(raw['tmdbId']),
        posterUrl: ShowPayloadHelper.asStringValue(raw['posterUrl']),
        tmdbData: recommendation.tmdbData,
      );
      await _recommenders.setFor(
        profileId: recommendation.profileId,
        parentKind: 'recommendation',
        parentId: id,
        entries: recommenders,
      );
    });
  }

  /// A parent's people, as the "Recommended by" field lists them.
  Future<List<RecommenderEntry>> recommendersOf({
    required String profileId,
    required String parentKind,
    required String parentId,
  }) async => [
    for (final row in await database.getRecommenders(
      profileId: profileId,
      parentKind: parentKind,
      parentId: parentId,
    ))
      (contactId: row.contactId, name: row.name),
  ];

  /// Fetches and stores one recommendation's TMDB details, for every row
  /// with its title ([storeFetchedDetails]). Returns false when there is
  /// nothing to fetch or the title is gone; throws when TMDB cannot answer.
  Future<bool> fillTmdbDetails(
    LocalRecommendation recommendation,
    TmdbDetailsFetcher fetchDetails,
  ) async {
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    final tmdbId = ShowPayloadHelper.asIntValue(raw['tmdbId']);
    if (tmdbId == null) return false;
    final mediaType = ShowPayloadHelper.mediaTypeOf(raw);
    return storeFetchedDetails(
      database,
      mediaType: mediaType,
      tmdbId: tmdbId,
      details: await fetchDetails(mediaType, tmdbId),
    );
  }
}
