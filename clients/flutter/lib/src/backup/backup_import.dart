// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';
import '../recommendations/share_bundle.dart';
import '../shows/show_payload_helper.dart';
import 'backup_export.dart';

/// What a file picked for Import Data turned out to be.
sealed class ImportFile {
  const ImportFile();
}

/// A profile or shows-only backup that passed the format and integrity
/// checks.
class BackupImportFile extends ImportFile {
  const BackupImportFile(this.backup);

  final Map<String, Object?> backup;

  int get showCount => _list(backup['shows']).length;
}

/// A friend invite, which belongs in the Friend Network.
class FriendInviteImportFile extends ImportFile {
  const FriendInviteImportFile({
    required this.name,
    required this.profileId,
    required this.secret,
  });

  final String name;
  final String profileId;
  final String secret;
}

/// A file that cannot be restored here, with the reason to show.
class RefusedImportFile extends ImportFile {
  const RefusedImportFile(this.message);

  final String message;
}

const _olderVersionMessage =
    "This backup is from an older version of MyTV and can't be restored.";

/// Reads a picked file the way the web's Import Data does: friend invites
/// go to the Friend Network, recommendation files to the Recs page, and a
/// backup must pass the server's format and integrity checks
/// (`server/backupFormat.ts`, `verifyBackupIntegrity` in
/// `server/routes/dataIO.ts`) before anything is written.
Future<ImportFile> readImportFile(String text) async {
  switch (readImportedBundle(text)) {
    case ShareCodeBundle():
      return const RefusedImportFile(
        'Recommendation files are handled on the Recs page.',
      );
    case FriendInviteBundle(:final name, :final profileId, :final secret):
      return FriendInviteImportFile(
        name: name,
        profileId: profileId,
        secret: secret,
      );
    case BackupBundle() || UnreadableBundle():
      break;
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(text.trim());
  } on FormatException {
    return const RefusedImportFile("This file isn't a MyTV backup.");
  }
  if (decoded is! Map) {
    return const RefusedImportFile("This file isn't a MyTV backup.");
  }
  final backup = decoded.cast<String, Object?>();
  final type = backup['type'];
  final isBackup =
      (type is String && type.startsWith('mytv-backup')) ||
      (type == null && backup['shows'] is List);
  if (!isBackup) {
    return const RefusedImportFile("This file isn't a MyTV backup.");
  }

  final format = backup['backupFormat'];
  if (format == null) return const RefusedImportFile(_olderVersionMessage);
  if (format is! int || format < 0) {
    return const RefusedImportFile("This backup's format isn't recognized.");
  }
  if (format > backupFormatVersion) {
    return const RefusedImportFile(
      'This backup was made by a newer version of MyTV. Update MyTV to restore it.',
    );
  }
  if (format < backupFormatVersion) {
    return const RefusedImportFile(_olderVersionMessage);
  }

  final claimed = backup['integrityHash'];
  if (claimed is! String) {
    return const RefusedImportFile(
      'Backup is missing its integrity hash — the file may have been modified.',
    );
  }
  final computed = await backupIntegrityHash(
    {...backup}..remove('integrityHash'),
  );
  if (computed != claimed) {
    return const RefusedImportFile(
      'Backup integrity check failed — the file may be corrupt or modified.',
    );
  }

  if (type == 'mytv-backup-full') {
    return const RefusedImportFile(
      'A Full Server Backup restores on the server. Use Import Data in the web app.',
    );
  }
  return BackupImportFile(backup);
}

/// What a merge added or changed, for the message afterwards.
class BackupMergeResult {
  const BackupMergeResult({
    this.showsAdded = 0,
    this.showsUpdated = 0,
    this.sourcesAdded = 0,
    this.recommendationsAdded = 0,
    this.friendsAdded = 0,
  });

  final int showsAdded;
  final int showsUpdated;
  final int sourcesAdded;
  final int recommendationsAdded;
  final int friendsAdded;
}

/// Merges [backup] into [profileId] by the server's Merge & Update rules
/// (the additive branch of `POST /api/import`), held to the same result by
/// the shared fixture `test/fixtures/backup-merge.json`:
///
/// - Shows match by TMDB id. A match takes the backup's watch state only
///   when the backup's copy is newer; a show without a TMDB id never
///   matches and is added.
/// - Sources match by name, ignoring case, and the profile's own wins.
///   "Same as" / "Provided by" links follow their source to its id here.
/// - Recommendations match by TMDB id, friends by name ignoring case;
///   matches are skipped.
/// - Settings and the profile itself are left alone, as on the server.
///
/// Every change is written as a local edit and queued for sync, so it
/// reaches the server like any other.
Future<BackupMergeResult> mergeBackupIntoProfile({
  required LocalDatabase database,
  required String profileId,
  required Map<String, Object?> backup,
  Uuid uuid = const Uuid(),
  int? now,
}) async {
  final mergeTime = now ?? DateTime.now().millisecondsSinceEpoch;
  final writer = _MergeWriter(database, profileId, uuid, mergeTime);
  final (showsAdded, showsUpdated) = await writer.mergeShows(
    _list(backup['shows']),
  );
  final sourcesAdded = await writer.mergeSources(_list(backup['sources']));
  final recommendationsAdded = await writer.mergeRecommendations(
    _list(backup['recommendations']),
  );
  final friendsAdded = await writer.mergeContacts(_list(backup['contacts']));
  return BackupMergeResult(
    showsAdded: showsAdded,
    showsUpdated: showsUpdated,
    sourcesAdded: sourcesAdded,
    recommendationsAdded: recommendationsAdded,
    friendsAdded: friendsAdded,
  );
}

class _MergeWriter {
  _MergeWriter(this.database, this.profileId, this.uuid, this.now);

  final LocalDatabase database;
  final String profileId;
  final Uuid uuid;
  final int now;

  Future<(int, int)> mergeShows(List<Map<String, Object?>> rows) async {
    final byTmdbId = <int, LocalShow>{};
    for (final show in await database.getShows(profileId: profileId)) {
      final tmdbId = ShowPayloadHelper.extractTmdbIdFromShow(show);
      if (tmdbId != null) byTmdbId[tmdbId] = show;
    }
    var added = 0;
    var updated = 0;
    for (final row in rows) {
      final title = ShowPayloadHelper.asStringValue(row['title']);
      if (title == null) continue;
      final tmdbId = ShowPayloadHelper.asIntValue(row['tmdbId']);
      final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
      final existing = tmdbId == null ? null : byTmdbId[tmdbId];
      if (existing != null) {
        if (updatedAt > existing.updatedAt) {
          await _updateShow(existing, row, updatedAt);
          updated++;
        }
        continue;
      }
      final show = await _addShow(row, title, updatedAt);
      if (tmdbId != null) byTmdbId[tmdbId] = show;
      added++;
    }
    return (added, updated);
  }

  Future<LocalShow> _addShow(
    Map<String, Object?> row,
    String title,
    int updatedAt,
  ) async {
    final id = uuid.v4();
    final status = ShowPayloadHelper.asStringValue(row['status']) ?? 'watching';
    final isArchived =
        ShowPayloadHelper.asBoolValue(row['isArchived']) ?? false;
    final service = ShowPayloadHelper.asStringValue(row['service']);
    final fields = {...row}
      ..remove('userId')
      ..['tmdbData'] = _decodedJson(row['tmdbData'])
      ..['progressVersion'] = 1;
    final payload = ShowPayloadHelper.buildShowPayload(
      id: id,
      profileId: profileId,
      title: title,
      service: service,
      status: status,
      isArchived: isArchived,
      updatedAt: updatedAt,
      existingPayload: fields,
    );
    final show = LocalShow(
      id: id,
      profileId: profileId,
      title: title,
      status: status,
      updatedAt: updatedAt,
      service: service,
      isArchived: isArchived,
      rawJson: jsonEncode(payload),
    );
    await database.upsertShow(show);
    await _enqueue('show', id, 'create', payload);
    return show;
  }

  /// The server's merge copies these from a newer backup; the title and
  /// service stay. TMDB data the backup lacks is kept, as it is only a
  /// cache here.
  Future<void> _updateShow(
    LocalShow show,
    Map<String, Object?> row,
    int updatedAt,
  ) async {
    final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final tmdbData = _decodedJson(row['tmdbData']);
    final updates = <String, Object?>{
      'currentSeason': ShowPayloadHelper.asIntValue(row['currentSeason']),
      'currentEpisode': ShowPayloadHelper.asIntValue(row['currentEpisode']),
      'posterUrl': row['posterUrl'],
      'rating': row['rating'],
      'comments': row['comments'],
      'lastWatchedAt': row['lastWatchedAt'],
      'totalSeasons': row['totalSeasons'],
      'totalEpisodes': row['totalEpisodes'],
      'lastAcknowledgedEpisode': row['lastAcknowledgedEpisode'],
      'tmdbData': ?tmdbData,
    };
    final status =
        ShowPayloadHelper.asStringValue(row['status']) ?? show.status;
    final isArchived =
        ShowPayloadHelper.asBoolValue(row['isArchived']) ?? show.isArchived;
    final payload = ShowPayloadHelper.buildShowPayload(
      id: show.id,
      profileId: show.profileId,
      title: show.title,
      service: show.service,
      status: status,
      isArchived: isArchived,
      updatedAt: updatedAt,
      existingPayload: existingPayload,
      payloadUpdates: updates,
    );
    // A progress change carries the version it was based on, as any other
    // progress edit does, so the server can tell it from a stale one.
    final changesProgress =
        updates['currentSeason'] != existingPayload['currentSeason'] ||
        updates['currentEpisode'] != existingPayload['currentEpisode'];
    if (changesProgress) {
      final base =
          ShowPayloadHelper.asIntValue(existingPayload['progressVersion']) ?? 1;
      payload['baseVersions'] = {'progress': base};
      payload['progressVersion'] = base + 1;
    }
    await database.upsertShow(
      LocalShow(
        id: show.id,
        profileId: show.profileId,
        title: show.title,
        status: status,
        updatedAt: updatedAt,
        service: show.service,
        isArchived: isArchived,
        rawJson: jsonEncode(payload),
      ),
    );
    await _enqueue('show', show.id, 'update', payload);
  }

  Future<int> mergeSources(List<Map<String, Object?>> rows) async {
    final idByName = <String, String>{
      for (final source in await database.getSources(profileId: profileId))
        _nameKey(source.name): source.id,
    };
    final known = idByName.values.toSet();
    // Each backup source id's id here: the profile's same-named source, or
    // the new one.
    final idHere = <String, String>{};
    final toAdd = <(Map<String, Object?>, String)>[];
    for (final row in rows) {
      final name = ShowPayloadHelper.asStringValue(row['name']);
      if (name == null) continue;
      final backupId = ShowPayloadHelper.asStringValue(row['id']);
      final existingId = idByName[_nameKey(name)];
      if (existingId != null) {
        if (backupId != null) idHere[backupId] = existingId;
        continue;
      }
      final id = uuid.v4();
      if (backupId != null) idHere[backupId] = id;
      idByName[_nameKey(name)] = id;
      toAdd.add((row, id));
    }

    String? link(Object? backupId) {
      final id = ShowPayloadHelper.asStringValue(backupId);
      return id == null ? null : idHere[id];
    }

    // A source is queued after the sources it links to, because the
    // server refuses a link to a source it does not have yet.
    final pending = [
      for (final (row, id) in toAdd)
        (
          row,
          id,
          link(row['aliasForSourceId']),
          link(row['aliasForSourceId']) == null
              ? link(row['providedBySourceId'])
              : null,
        ),
    ];
    while (pending.isNotEmpty) {
      final ready = pending
          .where(
            (p) => [p.$3, p.$4].every((t) => t == null || known.contains(t)),
          )
          .toList();
      // Links that only loop back on each other are dropped, as the
      // server would refuse them.
      final batch = ready.isNotEmpty
          ? ready
          : [for (final p in pending) (p.$1, p.$2, null, null)];
      for (final (row, id, sameAs, providedBy) in batch) {
        await _addSource(row, id, sameAs, providedBy);
        known.add(id);
      }
      pending.removeWhere((p) => batch.any((b) => b.$2 == p.$2));
    }
    return toAdd.length;
  }

  Future<void> _addSource(
    Map<String, Object?> row,
    String id,
    String? sameAs,
    String? providedBy,
  ) async {
    final name = ShowPayloadHelper.asStringValue(row['name'])!;
    final type = row['type'] == 'ota' ? 'ota' : 'streaming';
    final isActive = ShowPayloadHelper.asBoolValue(row['isActive']) ?? true;
    final networkName = ShowPayloadHelper.asStringValue(row['networkName']);
    final suspendedAt = ShowPayloadHelper.asIntValue(row['suspendedAt']);
    int version(String key) => ShowPayloadHelper.asIntValue(row[key]) ?? 1;
    final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
    final payload = <String, Object?>{
      'id': id,
      'profileId': profileId,
      'name': name,
      'type': type,
      'isActive': isActive,
      'networkName': networkName,
      'aliasForSourceId': sameAs,
      'providedBySourceId': providedBy,
      'suspendedAt': suspendedAt,
      'detailsVersion': version('detailsVersion'),
      'availabilityVersion': version('availabilityVersion'),
      'relationshipVersion': version('relationshipVersion'),
      'updatedAt': updatedAt,
    };
    await database.upsertSource(
      LocalSource(
        id: id,
        profileId: profileId,
        name: name,
        type: type,
        isActive: isActive,
        networkName: networkName,
        aliasForSourceId: sameAs,
        providedBySourceId: providedBy,
        suspendedAt: suspendedAt,
        detailsVersion: version('detailsVersion'),
        availabilityVersion: version('availabilityVersion'),
        relationshipVersion: version('relationshipVersion'),
        updatedAt: updatedAt,
        rawJson: jsonEncode(payload),
      ),
    );
    await _enqueue('source', id, 'create', payload);
  }

  Future<int> mergeRecommendations(List<Map<String, Object?>> rows) async {
    final tmdbIds = <int>{
      for (final rec in await database.getRecommendations(profileId: profileId))
        ?ShowPayloadHelper.asIntValue(
          ShowPayloadHelper.decodeObjectMap(rec.rawJson)['tmdbId'],
        ),
    };
    var added = 0;
    for (final row in rows) {
      final title = ShowPayloadHelper.asStringValue(row['title']);
      if (title == null) continue;
      final tmdbId = ShowPayloadHelper.asIntValue(row['tmdbId']);
      if (tmdbId != null && !tmdbIds.add(tmdbId)) continue;
      final id = uuid.v4();
      final recommender = ShowPayloadHelper.asStringValue(row['recommender']);
      final notes = ShowPayloadHelper.asStringValue(row['notes']);
      final service = ShowPayloadHelper.asStringValue(row['service']);
      final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
      final tmdbData = _decodedJson(row['tmdbData']);
      final payload = <String, Object?>{
        'id': id,
        'profileId': profileId,
        'title': title,
        'recommender': recommender,
        'notes': notes,
        'service': service,
        'tmdbId': ?tmdbId,
        'posterUrl': ?ShowPayloadHelper.asStringValue(row['posterUrl']),
        'tmdbData': ?tmdbData,
        'createdAt': ?ShowPayloadHelper.asIntValue(row['createdAt']),
        'updatedAt': updatedAt,
      };
      await database.upsertRecommendation(
        LocalRecommendation(
          id: id,
          profileId: profileId,
          title: title,
          updatedAt: updatedAt,
          recommender: recommender,
          notes: notes,
          service: service,
          rawJson: jsonEncode(payload),
        ),
      );
      await _enqueue('recommendation', id, 'create', payload);
      added++;
    }
    return added;
  }

  Future<int> mergeContacts(List<Map<String, Object?>> rows) async {
    final names = <String>{
      for (final contact in await database.getContacts(profileId: profileId))
        contact.name.toLowerCase(),
    };
    var added = 0;
    for (final row in rows) {
      final name = ShowPayloadHelper.asStringValue(row['name']);
      if (name == null || !names.add(name.toLowerCase())) continue;
      final id = uuid.v4();
      // Backups from before friends belonged to a profile kept the
      // friend's id in `profileId`, as the server's import allows for.
      final friendProfileId = ShowPayloadHelper.asStringValue(
        row.containsKey('friendProfileId')
            ? row['friendProfileId']
            : row['profileId'],
      );
      final secret = ShowPayloadHelper.asStringValue(row['secret']);
      final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
      final payload = <String, Object?>{
        'id': id,
        'profileId': profileId,
        'name': name,
        'friendProfileId': friendProfileId,
        'secret': secret,
        'updatedAt': updatedAt,
      };
      await database.upsertContact(
        LocalContact(
          id: id,
          profileId: profileId,
          name: name,
          updatedAt: updatedAt,
          friendProfileId: friendProfileId,
          secret: secret,
          rawJson: jsonEncode(payload),
        ),
      );
      await _enqueue('contact', id, 'create', payload);
      added++;
    }
    return added;
  }

  Future<void> _enqueue(
    String entityType,
    String entityId,
    String action,
    Map<String, Object?> payload,
  ) {
    return database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: uuid.v4(),
        profileId: profileId,
        entityType: entityType,
        entityId: entityId,
        action: action,
        payloadJson: jsonEncode(payload),
        createdAt: now,
      ),
    );
  }
}

String _nameKey(String name) => name.trim().toLowerCase();

List<Map<String, Object?>> _list(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is Map) item.cast<String, Object?>(),
];

/// The server keeps TMDB data as JSON text; the device keeps it decoded.
Map<String, Object?>? _decodedJson(Object? value) {
  if (value is Map) return value.cast<String, Object?>();
  if (value is! String || value.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(value);
    return decoded is Map ? decoded.cast<String, Object?>() : null;
  } on FormatException {
    return null;
  }
}
