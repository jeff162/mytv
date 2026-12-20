// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/title_details.dart';
import '../local/title_freshness.dart';
import '../shows/title_identity.dart';

class SyncOperation {
  const SyncOperation({
    required this.operationId,
    required this.deviceId,
    required this.profileId,
    required this.entityType,
    required this.action,
    required this.createdAt,
    this.entityId,
    this.payload,
    this.appliedAt,
    this.request,
  });

  final String operationId;
  final String deviceId;
  final String profileId;
  final String entityType;
  final String? entityId;
  final String action;
  final Map<String, Object?>? payload;
  final int createdAt;
  final int? appliedAt;
  final SyncRequestMeta? request;

  Map<String, Object?> toJson() {
    return {
      'operationId': operationId,
      'deviceId': deviceId,
      'profileId': profileId,
      'entityType': entityType,
      'entityId': entityId,
      'action': action,
      'payload': payload,
      'createdAt': createdAt,
      'appliedAt': appliedAt,
      'request': request?.toJson(),
    };
  }

  factory SyncOperation.fromJson(Map<String, Object?> json) {
    final requestJson = json['request'];
    return SyncOperation(
      operationId: json['operationId'] as String,
      deviceId: json['deviceId'] as String,
      profileId: json['profileId'] as String,
      entityType: json['entityType'] as String,
      entityId: json['entityId'] as String?,
      action: json['action'] as String,
      payload: (json['payload'] as Map?)?.cast<String, Object?>(),
      createdAt: (json['createdAt'] as num).toInt(),
      appliedAt: (json['appliedAt'] as num?)?.toInt(),
      request: requestJson is Map<String, Object?>
          ? SyncRequestMeta.fromJson(requestJson)
          : null,
    );
  }
}

class SyncRequestMeta {
  const SyncRequestMeta({this.method, this.url});

  final String? method;
  final String? url;

  Map<String, Object?> toJson() {
    return {'method': method, 'url': url};
  }

  factory SyncRequestMeta.fromJson(Map<String, Object?> json) {
    return SyncRequestMeta(
      method: json['method'] as String?,
      url: json['url'] as String?,
    );
  }
}

class SyncDevice {
  const SyncDevice({
    required this.deviceId,
    required this.profileId,
    required this.lastPulledSequence,
    required this.createdAt,
    required this.updatedAt,
    required this.lastSeenAt,
    this.name,
  });

  final String deviceId;
  final String profileId;
  final String? name;
  final int lastPulledSequence;
  final int createdAt;
  final int updatedAt;
  final int lastSeenAt;

  factory SyncDevice.fromJson(Map<String, Object?> json) {
    return SyncDevice(
      deviceId: json['deviceId'] as String,
      profileId: json['profileId'] as String,
      name: json['name'] as String?,
      lastPulledSequence: (json['lastPulledSequence'] as num).toInt(),
      createdAt: (json['createdAt'] as num).toInt(),
      updatedAt: (json['updatedAt'] as num).toInt(),
      lastSeenAt: (json['lastSeenAt'] as num).toInt(),
    );
  }
}

/// The server's sync generations for a profile: numbers it raises when a
/// restore or wipe replaces the profile's data or the household source list
/// (`server/services/syncGenerations.ts`). A device that synced against
/// different numbers is holding data the server replaced.
class SyncGenerations {
  const SyncGenerations({
    required this.profile,
    required this.householdSources,
  });

  final int profile;
  final int householdSources;

  static SyncGenerations? fromJson(Object? json) {
    if (json is! Map) return null;
    final profile = json['profile'];
    final householdSources = json['householdSources'];
    if (profile is! num || householdSources is! num) return null;
    return SyncGenerations(
      profile: profile.toInt(),
      householdSources: householdSources.toInt(),
    );
  }
}

/// One run of the server (`server/serverStarts.ts`): its number among the
/// server's runs and a random id. A device keeps the run it last synced
/// during, and a server that no longer has it was put back from an older
/// copy of its database.
class ServerStart {
  const ServerStart({required this.number, required this.id});

  final int number;
  final String id;

  static ServerStart? fromJson(Object? json) {
    if (json is! Map) return null;
    final number = json['number'];
    final id = json['id'];
    if (number is! num || id is! String || id.isEmpty) return null;
    return ServerStart(number: number.toInt(), id: id);
  }
}

/// A profile's current rows on the server, with the cursor and generations
/// they match, read together (`GET /api/sync/snapshot`) so a device that
/// joins the profile starts from a consistent copy.
class ProfileSnapshot {
  const ProfileSnapshot({
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    required this.received,
    required this.cursor,
    required this.generations,
    this.sent = const [],
    this.recommenders = const [],
    this.episodeMarks = const [],
    this.mergedShows = const {},
    this.mergedRecommendations = const {},
  });

  final List<Map<String, Object?>> shows;
  final List<Map<String, Object?>> sources;
  final List<Map<String, Object?>> recommendations;
  final List<Map<String, Object?>> contacts;
  final List<Map<String, Object?>> received;
  final List<Map<String, Object?>> sent;
  final List<Map<String, Object?>> recommenders;
  final List<Map<String, Object?>> episodeMarks;

  /// Ids of shows and recommendations the server combined into another copy
  /// of the same title (server/services/titleCopies.ts). It applies changes
  /// to one to the copy it kept.
  final Set<String> mergedShows;
  final Set<String> mergedRecommendations;
  final int cursor;
  final SyncGenerations generations;

  static ProfileSnapshot? fromJson(Map<String, Object?> json) {
    final cursor = json['cursor'];
    final generations = SyncGenerations.fromJson(json['generations']);
    if (cursor is! num || generations == null) return null;
    List<Map<String, Object?>> rows(String key) => [
      for (final row in (json[key] as List<dynamic>? ?? const []))
        if (row is Map) row.cast<String, Object?>(),
    ];
    final merged = json['mergedCopies'];
    Set<String> mergedIds(String key) => {
      if (merged is Map)
        for (final id in (merged[key] as List<dynamic>? ?? const []))
          if (id is String) id,
    };
    return ProfileSnapshot(
      shows: rows('shows'),
      sources: rows('sources'),
      recommendations: rows('recommendations'),
      contacts: rows('contacts'),
      received: rows('received'),
      sent: rows('sent'),
      recommenders: rows('recommenders'),
      episodeMarks: rows('episodeMarks'),
      mergedShows: mergedIds('shows'),
      mergedRecommendations: mergedIds('recommendations'),
      cursor: cursor.toInt(),
      generations: generations,
    );
  }
}

/// The server's titles for a profile, with the age of each copy there
/// (`GET /api/sync/titles`).
class ServerTitleIndex {
  const ServerTitleIndex({required this.server, required this.titles});

  final TitleHolder server;
  final List<ServerTitleEntry> titles;

  static ServerTitleIndex? fromJson(Map<String, Object?> json) {
    final watchRegion = json['watchRegion'];
    final titles = json['titles'];
    if (watchRegion is! String || titles is! List<dynamic>) return null;
    return ServerTitleIndex(
      server: TitleHolder(
        watchRegion: watchRegion,
        asksTmdb: json['asksTmdb'] == true,
      ),
      titles: [for (final row in titles) ?ServerTitleEntry.fromJson(row)],
    );
  }
}

typedef TitleId = ({MediaType mediaType, int tmdbId});

TitleId? _titleId(Object? json) {
  if (json is! Map) return null;
  final mediaType = json['mediaType'] == null
      ? null
      : readMediaType(json['mediaType']);
  final tmdbId = json['tmdbId'];
  return mediaType == null || tmdbId is! num
      ? null
      : (mediaType: mediaType, tmdbId: tmdbId.toInt());
}

class ServerTitleEntry {
  const ServerTitleEntry(this.id, this.copy);

  final TitleId id;
  final TitleCopy copy;

  static ServerTitleEntry? fromJson(Object? json) {
    final id = _titleId(json);
    if (id == null || json is! Map) return null;
    return ServerTitleEntry(
      id,
      TitleCopy(
        hasDetails: json['hasDetails'] == true,
        hasPoster: json['hasPoster'] == true,
        watchRegion: json['watchRegion'] as String?,
        fetchedAt: (json['fetchedAt'] as num?)?.toInt(),
      ),
    );
  }
}

/// A title as the server gives it.
class ServerTitle {
  const ServerTitle({
    required this.mediaType,
    required this.tmdbId,
    this.posterUrl,
    this.details,
    this.fetchedAt,
  });

  final MediaType mediaType;
  final int tmdbId;
  final String? posterUrl;
  final TitleDetails? details;
  final int? fetchedAt;

  TitleCopy get copy => TitleCopy(
    hasDetails: details != null,
    hasPoster: posterUrl != null,
    watchRegion: details?['watch_region'] as String?,
    fetchedAt: fetchedAt,
  );

  static ServerTitle? fromJson(Object? json) {
    final id = _titleId(json);
    if (id == null || json is! Map) return null;
    return ServerTitle(
      mediaType: id.mediaType,
      tmdbId: id.tmdbId,
      posterUrl: json['posterUrl'] as String?,
      details: parseTitleDetails(json['tmdbData']),
      fetchedAt: (json['fetchedAt'] as num?)?.toInt(),
    );
  }
}

/// What `POST /api/sync/titles` did: when each title the server took was
/// fetched, as it stored it, and the titles asked for.
typedef TitleExchange = ({
  List<({TitleId id, int? fetchedAt})> stored,
  List<ServerTitle> titles,
});

TitleExchange readTitleExchange(Map<String, Object?> json) => (
  stored: [
    for (final row in json['stored'] as List<dynamic>? ?? const [])
      if (_titleId(row) case final id?)
        (id: id, fetchedAt: ((row as Map)['fetchedAt'] as num?)?.toInt()),
  ],
  titles: [
    for (final row in json['titles'] as List<dynamic>? ?? const [])
      ?ServerTitle.fromJson(row),
  ],
);

/// What a household send did (`POST /api/share/send-local`): who got a
/// send and how many shows it carried, and who was skipped because they
/// already had every show.
class HouseholdSendResult {
  const HouseholdSendResult({required this.sent, required this.skipped});

  final List<({String profileId, int showCount})> sent;
  final List<String> skipped;

  static HouseholdSendResult fromJson(Map<String, Object?> json) {
    return HouseholdSendResult(
      sent: [
        for (final row in (json['sent'] as List<dynamic>? ?? const []))
          if (row is Map && row['profileId'] is String)
            (
              profileId: row['profileId'] as String,
              showCount: (row['showCount'] as num?)?.toInt() ?? 0,
            ),
      ],
      skipped: [
        for (final id in (json['skipped'] as List<dynamic>? ?? const []))
          if (id is String) id,
      ],
    );
  }
}

/// The server's answer to a device adding its profile with its data
/// (`POST /api/sync/profiles`): how its changes were handled, as for a
/// push, plus the profile as the server stored it and where this device's
/// cursor now stands.
class AddProfileResponse {
  const AddProfileResponse({
    required this.push,
    required this.profile,
    required this.generations,
  });

  final SyncPushResponse push;
  final Map<String, Object?> profile;
  final SyncGenerations generations;

  int get cursor => push.cursor;

  static AddProfileResponse? fromJson(Map<String, Object?> json) {
    final profile = json['profile'];
    final generations = SyncGenerations.fromJson(json['generations']);
    if (profile is! Map || generations == null) return null;
    return AddProfileResponse(
      push: SyncPushResponse.fromJson(json),
      profile: profile.cast<String, Object?>(),
      generations: generations,
    );
  }
}

/// Why a sync stopped to ask the user before going on.
enum SyncResetKind {
  /// The profile was restored or wiped on the server.
  profileRestored,

  /// The household source list was restored or cleared on the server.
  householdSourcesRestored,

  /// The server no longer keeps the changes this device missed (it was
  /// away longer than the server holds them), and it has changes of its
  /// own the server will not take.
  deviceAway,
}

/// A reset waiting for the user's answer, with what it would cost them.
class PendingSyncReset {
  const PendingSyncReset({
    required this.profileId,
    required this.kind,
    required this.unsyncedChanges,
  });

  final String profileId;
  final SyncResetKind kind;

  /// The changes on this device the server's copy would replace: all of
  /// the profile's, or for a household sources reset its source changes.
  final int unsyncedChanges;
}

/// Thrown by a sync that found a reset waiting for the user's answer. The
/// device's queued changes for the reset scope are kept until then.
class SyncResetPending implements Exception {
  const SyncResetPending(this.kind);

  final SyncResetKind kind;

  @override
  String toString() => 'SyncResetPending($kind)';
}

class SyncPushResponse {
  const SyncPushResponse({
    required this.success,
    required this.accepted,
    required this.applied,
    required this.storedOnly,
    required this.skipped,
    required this.cursor,
    required this.snapshotRequired,
    required this.errors,
    this.conflicts = const [],
    this.partial = const [],
    this.profileResetRequired = false,
    this.householdSourcesResetRequired = false,
  });

  /// The server refused this push's changes for the profile, or for the
  /// household source list, because the device sent a generation that is
  /// no longer current. Those changes were not stored.
  final bool profileResetRequired;
  final bool householdSourcesResetRequired;

  final bool success;
  final int accepted;
  final int applied;
  final int storedOnly;
  final int skipped;
  final int cursor;

  /// The push's cursor is older than the point the server has purged its
  /// log to, so this device missed changes that are gone. Nothing was
  /// stored.
  final bool snapshotRequired;
  final List<SyncPushError> errors;

  /// Changes refused because they collide with one made elsewhere. They
  /// were not stored, and stay queued, held for the user to decide.
  final List<SyncPushConflict> conflicts;

  /// Updates the server applied with some fields left out, because a
  /// newer edit of those fields was made elsewhere. The rest applied.
  final List<SyncPushPartial> partial;

  bool get needsReconcilePull => skipped > 0 || snapshotRequired;

  Set<String> get errorOperationIds => errors
      .map((error) => error.operationId)
      .whereType<String>()
      .where((operationId) => operationId.isNotEmpty)
      .toSet();

  String get errorSummary {
    final uniqueReasons = errors
        .map((error) => error.error.trim())
        .where((error) => error.isNotEmpty)
        .toSet()
        .toList();
    if (uniqueReasons.isEmpty) return 'sync operation rejected';
    if (uniqueReasons.length == 1) return uniqueReasons.single;
    return uniqueReasons.join('; ');
  }

  factory SyncPushResponse.fromJson(Map<String, Object?> json) {
    final errorsJson = json['errors'] as List<dynamic>? ?? <dynamic>[];
    final resetRequired = json['resetRequired'];
    bool reset(String key) =>
        resetRequired is Map && resetRequired[key] == true;
    return SyncPushResponse(
      profileResetRequired: reset('profile'),
      householdSourcesResetRequired: reset('householdSources'),
      success: (json['success'] as bool?) ?? false,
      accepted: (json['accepted'] as num?)?.toInt() ?? 0,
      applied: (json['applied'] as num?)?.toInt() ?? 0,
      storedOnly: (json['storedOnly'] as num?)?.toInt() ?? 0,
      skipped: (json['skipped'] as num?)?.toInt() ?? 0,
      cursor: (json['cursor'] as num?)?.toInt() ?? 0,
      snapshotRequired: (json['snapshotRequired'] as bool?) ?? false,
      errors: errorsJson
          .whereType<Map<String, Object?>>()
          .map(SyncPushError.fromJson)
          .toList(),
      conflicts: (json['conflicts'] as List<dynamic>? ?? const [])
          .whereType<Map<String, Object?>>()
          .map(SyncPushConflict.fromJson)
          .toList(),
      partial: (json['partial'] as List<dynamic>? ?? const [])
          .whereType<Map<String, Object?>>()
          .map(SyncPushPartial.fromJson)
          .whereType<SyncPushPartial>()
          .toList(),
    );
  }
}

class SyncPushPartial {
  const SyncPushPartial({required this.operationId, required this.fields});

  final String operationId;

  /// The fields that lost to a newer edit made elsewhere.
  final List<String> fields;

  static SyncPushPartial? fromJson(Map<String, Object?> json) {
    final operationId = json['operationId'];
    if (operationId is! String) return null;
    return SyncPushPartial(
      operationId: operationId,
      fields: [
        for (final field in (json['fields'] as List? ?? const []))
          if (field is String) field,
      ],
    );
  }
}

/// A change refused as a collision, with the server's [row], or null when
/// the server no longer has it.
class SyncPushConflict {
  const SyncPushConflict({required this.operationId, required this.row});

  final String operationId;
  final Map<String, Object?>? row;

  factory SyncPushConflict.fromJson(Map<String, Object?> json) =>
      SyncPushConflict(
        operationId: json['operationId'] as String,
        row: json['row'] as Map<String, Object?>?,
      );
}

class SyncPushError {
  const SyncPushError({required this.operationId, required this.error});

  final String? operationId;
  final String error;

  factory SyncPushError.fromJson(Map<String, Object?> json) {
    return SyncPushError(
      operationId: json['operationId'] as String?,
      error: json['error'] as String? ?? 'Unknown sync error',
    );
  }
}

class PullSyncResponse {
  const PullSyncResponse({
    required this.success,
    required this.cursor,
    required this.latestSequence,
    required this.hasMore,
    required this.snapshotRequired,
    required this.operations,
  });

  final bool success;
  final int cursor;
  final int latestSequence;
  final bool hasMore;

  /// The cursor is older than the point the server has purged its log to,
  /// so the operations returned do not cover everything this device
  /// missed, and it has to refresh from the server's current rows.
  final bool snapshotRequired;
  final List<SyncOperationWithSequence> operations;

  factory PullSyncResponse.fromJson(Map<String, Object?> json) {
    final ops = (json['operations'] as List<dynamic>? ?? <dynamic>[])
        .whereType<Map<String, Object?>>()
        .map(SyncOperationWithSequence.fromJson)
        .toList();

    return PullSyncResponse(
      success: (json['success'] as bool?) ?? false,
      cursor: (json['cursor'] as num).toInt(),
      latestSequence: (json['latestSequence'] as num).toInt(),
      hasMore: (json['hasMore'] as bool?) ?? false,
      snapshotRequired: (json['snapshotRequired'] as bool?) ?? false,
      operations: ops,
    );
  }
}

class SyncOperationWithSequence extends SyncOperation {
  const SyncOperationWithSequence({
    required super.operationId,
    required super.deviceId,
    required super.profileId,
    required super.entityType,
    required super.action,
    required super.createdAt,
    required this.sequence,
    required this.receivedAt,
    super.entityId,
    super.payload,
    super.appliedAt,
    super.request,
  });

  final int sequence;
  final int receivedAt;

  factory SyncOperationWithSequence.fromJson(Map<String, Object?> json) {
    final base = SyncOperation.fromJson(json);
    return SyncOperationWithSequence(
      operationId: base.operationId,
      deviceId: base.deviceId,
      profileId: base.profileId,
      entityType: base.entityType,
      action: base.action,
      createdAt: base.createdAt,
      entityId: base.entityId,
      payload: base.payload,
      appliedAt: base.appliedAt,
      request: base.request,
      sequence: (json['sequence'] as num).toInt(),
      receivedAt: (json['receivedAt'] as num).toInt(),
    );
  }
}
