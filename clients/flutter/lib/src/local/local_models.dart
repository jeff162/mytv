// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../shows/title_identity.dart';
import 'title_details.dart';
import 'title_freshness.dart';

class LocalShow {
  const LocalShow({
    required this.id,
    required this.profileId,
    required this.title,
    required this.status,
    required this.updatedAt,
    this.service,
    this.isArchived = false,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String title;
  final String status;
  final int updatedAt;
  final String? service;
  final bool isArchived;
  final String? rawJson;

  factory LocalShow.fromRow(Map<String, Object?> row) {
    return LocalShow(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      title: row['title'] as String,
      status: row['status'] as String,
      updatedAt: _asInt(row['updatedAt']) ?? 0,
      service: row['service'] as String?,
      isArchived: row['isArchived'] == 1 || row['isArchived'] == true,
      rawJson: row['rawJson'] as String?,
    );
  }
}

/// What this device knows about a show or movie from TMDB, shared by every
/// profile's rows with its media type and TMDB id.
class LocalTitle {
  const LocalTitle({
    required this.mediaType,
    required this.tmdbId,
    this.posterUrl,
    this.tmdbDataText,
    this.watchRegion,
    this.fetchedAt,
  });

  final MediaType mediaType;
  final int tmdbId;

  final String? posterUrl;

  /// The stored details as JSON text.
  final String? tmdbDataText;
  final String? watchRegion;

  /// When TMDB gave the details, to this device or to the server, or null
  /// when they came inside a row and nothing says how old they are.
  final int? fetchedAt;

  TitleDetails? get details => parseTitleDetails(tmdbDataText);

  TitleCopy get copy => TitleCopy(
    hasDetails: tmdbDataText != null,
    hasPoster: posterUrl != null,
    watchRegion: watchRegion,
    fetchedAt: fetchedAt,
  );

  factory LocalTitle.fromRow(Map<String, Object?> row) => LocalTitle(
    mediaType: _mediaType(row['mediaType']),
    tmdbId: row['tmdbId'] as int,
    posterUrl: row['posterUrl'] as String?,
    tmdbDataText: row['tmdbData'] as String?,
    watchRegion: row['watchRegion'] as String?,
    fetchedAt: _asInt(row['fetchedAt']),
  );
}

class LocalSource {
  const LocalSource({
    required this.id,
    required this.profileId,
    required this.name,
    required this.type,
    required this.isActive,
    required this.updatedAt,
    this.detailsVersion = 1,
    this.availabilityVersion = 1,
    this.relationshipVersion = 1,
    this.networkName,
    this.aliasForSourceId,
    this.providedBySourceId,
    this.suspendedAt,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String name;
  final String type;
  final bool isActive;
  final int updatedAt;
  final int detailsVersion;
  final int availabilityVersion;
  final int relationshipVersion;
  final String? networkName;
  final String? aliasForSourceId;
  final String? providedBySourceId;
  final int? suspendedAt;
  final String? rawJson;

  factory LocalSource.fromRow(Map<String, Object?> row) {
    return LocalSource(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      name: row['name'] as String,
      type: row['type'] as String,
      isActive: row['isActive'] == 1 || row['isActive'] == true,
      updatedAt: _asInt(row['updatedAt']) ?? 0,
      detailsVersion: _asInt(row['detailsVersion']) ?? 1,
      availabilityVersion: _asInt(row['availabilityVersion']) ?? 1,
      relationshipVersion: _asInt(row['relationshipVersion']) ?? 1,
      networkName: row['networkName'] as String?,
      aliasForSourceId: row['aliasForSourceId'] as String?,
      providedBySourceId: row['providedBySourceId'] as String?,
      suspendedAt: _asInt(row['suspendedAt']),
      rawJson: row['rawJson'] as String?,
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

// A received or sent row's media type. The database and the server only
// hold valid ones, so anything else reads as TV like a missing one.
MediaType _mediaType(Object? value) => readMediaType(value) ?? MediaType.tv;

class LocalRecommendation {
  const LocalRecommendation({
    required this.id,
    required this.profileId,
    required this.title,
    required this.updatedAt,
    this.notes,
    this.service,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String title;
  final int updatedAt;

  // Who recommended it is in the recommender rows ([LocalRecommender]).
  final String? notes;
  final String? service;
  final String? rawJson;

  /// TMDB's details of its title, as the server's `tmdbData`, or null before
  /// they are first fetched. Like a show's they are cache data: shared by the
  /// device's profiles, refreshed daily, and never synced as a user change.
  Map<String, Object?>? get tmdbData =>
      parseTitleDetails(_decodeRaw(rawJson)['tmdbData']);

  factory LocalRecommendation.fromRow(Map<String, Object?> row) {
    return LocalRecommendation(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      title: row['title'] as String,
      updatedAt: _asInt(row['updatedAt']) ?? 0,
      notes: row['notes'] as String?,
      service: row['service'] as String?,
      rawJson: row['rawJson'] as String?,
    );
  }
}

/// "This friend sent me this show": one row per show per imported share
/// code, matching the server's `received_recommendations`. Rows are only
/// ever created, here or on the server, and sync both ways.
class LocalReceivedRecommendation {
  const LocalReceivedRecommendation({
    required this.id,
    required this.profileId,
    required this.contactId,
    required this.friendProfileId,
    required this.receivedAt,
    required this.mediaType,
    this.tmdbId,
    this.title,
  });

  final String id;
  final String profileId;

  /// The friend the code was from when it was imported, kept for the
  /// server's schema.
  final String contactId;

  /// The sender's profile id. Matching uses it rather than [contactId],
  /// which changes when a friend is deleted and added again.
  final String friendProfileId;
  final int receivedAt;
  final MediaType mediaType;
  final int? tmdbId;
  final String? title;

  factory LocalReceivedRecommendation.fromRow(Map<String, Object?> row) {
    return LocalReceivedRecommendation(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      contactId: row['contactId'] as String,
      friendProfileId: row['friendProfileId'] as String,
      receivedAt: _asInt(row['receivedAt']) ?? 0,
      mediaType: _mediaType(row['mediaType']),
      tmdbId: _asInt(row['tmdbId']),
      title: row['title'] as String?,
    );
  }

  /// The row, which is also the sync payload.
  Map<String, Object?> toRow() => {
    'id': id,
    'profileId': profileId,
    'contactId': contactId,
    'friendProfileId': friendProfileId,
    'receivedAt': receivedAt,
    'mediaType': mediaType.name,
    'tmdbId': tmdbId,
    'title': title,
  };
}

/// "I sent this friend this show": one row per show per tagged friend per
/// Friends share, matching the server's `sent_recommendations`. Keyed by
/// the friend's profile id and the show's media type, TMDB id and title,
/// which outlive the contact row and the library show. Rows are only ever created, here
/// or on the server, and sync both ways as the `sent` entity.
class LocalSentRecommendation {
  const LocalSentRecommendation({
    required this.id,
    required this.profileId,
    required this.friendProfileId,
    required this.title,
    required this.sentAt,
    required this.mediaType,
    this.tmdbId,
  });

  final String id;
  final String profileId;
  final String friendProfileId;
  final String title;
  final int sentAt;
  final MediaType mediaType;
  final int? tmdbId;

  factory LocalSentRecommendation.fromRow(Map<String, Object?> row) {
    return LocalSentRecommendation(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      friendProfileId: row['friendProfileId'] as String,
      title: row['title'] as String,
      sentAt: _asInt(row['sentAt']) ?? 0,
      mediaType: _mediaType(row['mediaType']),
      tmdbId: _asInt(row['tmdbId']),
    );
  }

  /// The row, which is also the sync payload.
  Map<String, Object?> toRow() => {
    'id': id,
    'profileId': profileId,
    'friendProfileId': friendProfileId,
    'title': title,
    'sentAt': sentAt,
    'mediaType': mediaType.name,
    'tmdbId': tmdbId,
  };
}

/// The state a mark gives its episode. The web's `episodeMarks.ts` has the
/// rules.
enum EpisodeMarkState { watched, skipped, unwatched, cleared }

/// An exception to a show's position: one episode watched, skipped or
/// unwatched whatever the position says, matching the server's
/// `episode_marks`. Only ever set, and the newest edit of each wins. Syncs as
/// the `episode_mark` entity.
class LocalEpisodeMark {
  const LocalEpisodeMark({
    required this.profileId,
    required this.showId,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.state,
    required this.updatedAt,
    this.tmdbEpisodeId,
  });

  final String profileId;
  final String showId;
  final int seasonNumber;
  final int episodeNumber;
  final EpisodeMarkState state;
  final int? tmdbEpisodeId;
  final int updatedAt;

  /// Derived from the episode, as the server's `episodeMarkId`, so two
  /// devices marking one episode make one row.
  String get id => '$showId:$seasonNumber:$episodeNumber';

  /// A mark from sync, a backup or this device, or null when it names no
  /// episode or state, as the web's `readEpisodeMark`.
  static LocalEpisodeMark? read(
    Map<String, Object?> row, {
    required String profileId,
    String? showId,
  }) {
    final show = showId ?? row['showId'];
    final season = row['seasonNumber'];
    final episode = row['episodeNumber'];
    final updatedAt = row['updatedAt'];
    final tmdbEpisodeId = row['tmdbEpisodeId'];
    final state = EpisodeMarkState.values
        .where((value) => value.name == row['state'])
        .firstOrNull;
    if (show is! String || show.isEmpty || state == null) return null;
    if (season is! int || season < 0) return null;
    if (episode is! int || episode < 1) return null;
    if (updatedAt is! int || updatedAt < 0) return null;
    return LocalEpisodeMark(
      profileId: profileId,
      showId: show,
      seasonNumber: season,
      episodeNumber: episode,
      state: state,
      tmdbEpisodeId: tmdbEpisodeId is int && tmdbEpisodeId > 0
          ? tmdbEpisodeId
          : null,
      updatedAt: updatedAt,
    );
  }

  /// The row, which is also the sync payload.
  Map<String, Object?> toRow() => {
    'id': id,
    'profileId': profileId,
    'showId': showId,
    'seasonNumber': seasonNumber,
    'episodeNumber': episodeNumber,
    'state': state.name,
    'tmdbEpisodeId': tmdbEpisodeId,
    'updatedAt': updatedAt,
  };
}

/// "This person recommended this show or recommendation": one row per
/// parent and person, matching the server's `recommenders`. Linked to a
/// friend by [contactId] when the person is one, and named by [name], which
/// the database keeps as the friend's current name and keeps when the
/// friend is deleted. Rows are only added or removed, and sync both ways as
/// the `recommender` entity (see `recommender_rows.dart`).
class LocalRecommender {
  const LocalRecommender({
    required this.id,
    required this.profileId,
    required this.parentKind,
    required this.parentId,
    required this.name,
    required this.createdAt,
    this.contactId,
  });

  final String id;
  final String profileId;

  /// `show` or `recommendation`.
  final String parentKind;
  final String parentId;
  final String? contactId;
  final String name;
  final int createdAt;

  factory LocalRecommender.fromRow(Map<String, Object?> row) {
    return LocalRecommender(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      parentKind: row['parentKind'] as String,
      parentId: row['parentId'] as String,
      contactId: row['contactId'] as String?,
      name: row['name'] as String,
      createdAt: _asInt(row['createdAt']) ?? 0,
    );
  }

  /// The row, which is also the sync payload.
  Map<String, Object?> toRow() => {
    'id': id,
    'profileId': profileId,
    'parentKind': parentKind,
    'parentId': parentId,
    'contactId': contactId,
    'name': name,
    'createdAt': createdAt,
  };
}

class LocalContact {
  const LocalContact({
    required this.id,
    required this.profileId,
    required this.name,
    required this.updatedAt,
    this.friendProfileId,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String name;
  final int updatedAt;
  final String? friendProfileId;
  final String? rawJson;

  factory LocalContact.fromRow(Map<String, Object?> row) {
    return LocalContact(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      name: row['name'] as String,
      updatedAt: _asInt(row['updatedAt']) ?? 0,
      friendProfileId: row['friendProfileId'] as String?,
      rawJson: row['rawJson'] as String?,
    );
  }
}

class LocalSyncQueueItem {
  const LocalSyncQueueItem({
    required this.operationId,
    required this.profileId,
    required this.entityType,
    required this.action,
    required this.createdAt,
    this.entityId,
    this.payloadJson,
    this.appliedAt,
    this.collisionJson,
  });

  final String operationId;
  final String profileId;
  final String entityType;
  final String action;
  final int createdAt;
  final String? entityId;
  final String? payloadJson;
  final int? appliedAt;

  /// Set while the change is held back because it collides with one made
  /// elsewhere, until the user decides: the collision's kind and the other
  /// version (see `SyncCollision`). Held changes are not sent.
  final String? collisionJson;

  bool get isHeld => collisionJson != null;
}

class LocalEntityCounts {
  const LocalEntityCounts({
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    required this.queuedOperations,
  });

  final int shows;
  final int sources;
  final int recommendations;
  final int contacts;
  final int queuedOperations;
}

Map<String, Object?> _decodeRaw(String? rawJson) {
  if (rawJson == null || rawJson.isEmpty) return const {};
  try {
    final decoded = jsonDecode(rawJson);
    return decoded is Map ? decoded.cast<String, Object?>() : const {};
  } on FormatException {
    return const {};
  }
}
