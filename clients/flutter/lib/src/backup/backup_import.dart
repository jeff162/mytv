// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../generated/shared_messages.dart';
import '../local/local_database.dart';
import '../local/local_models.dart';
import '../recommendations/recommender_rows.dart';
import '../recommendations/share_bundle.dart';
import '../session/profile_avatar.dart';
import '../session/session_bootstrap.dart';
import '../shows/episode_marks.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';
import '../shows/show_rating.dart';
import '../shows/show_status.dart';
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
  const FriendInviteImportFile({required this.name, required this.profileId});

  final String name;
  final String profileId;
}

/// A file that cannot be restored here, with the reason to show.
class RefusedImportFile extends ImportFile {
  const RefusedImportFile(this.message);

  final String message;
}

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
    case FriendInviteBundle(:final name, :final profileId):
      return FriendInviteImportFile(name: name, profileId: profileId);
    case BackupBundle() ||
        UnreadableBundle() ||
        DamagedBundle() ||
        OtherVersionBundle():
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
  if (format == null) {
    return const RefusedImportFile(SharedMessages.backupOlder);
  }
  if (format is! int || format < 0) {
    return const RefusedImportFile(SharedMessages.backupFormatUnknown);
  }
  if (format > backupFormatVersion) {
    return const RefusedImportFile(SharedMessages.backupNewer);
  }
  if (format < oldestRestorableBackupFormat) {
    return const RefusedImportFile(SharedMessages.backupOlder);
  }

  final claimed = backup['integrityHash'];
  if (claimed is! String) {
    return const RefusedImportFile(SharedMessages.backupHashMissing);
  }
  final computed = await backupIntegrityHash(
    {...backup}..remove('integrityHash'),
  );
  if (computed != claimed) {
    return const RefusedImportFile(SharedMessages.backupHashMismatch);
  }

  if (type == 'mytv-backup-full') {
    return const RefusedImportFile(
      'A Full Server Backup restores on the server. Use Import Data in the web app.',
    );
  }
  final current = upgradeBackupFormat(backup, format);
  if (_list(current['shows']).any((show) => !isValidRating(show['rating']))) {
    return RefusedImportFile(SharedMessages.backupRatingInvalid(maxRating));
  }
  if (_list(current['shows']).any(
    (show) => show['status'] != null && !ShowStatus.isValid(show['status']),
  )) {
    return RefusedImportFile(
      SharedMessages.backupStatusInvalid(ShowStatus.all.join(', ')),
    );
  }
  // A title without a media type reads as TV. One that is not a media type
  // is refused, as the server's `readBackupMediaTypes` refuses it.
  final titles = _withMediaTypes(current);
  if (titles == null) {
    return const RefusedImportFile(SharedMessages.backupUnreadableTitle);
  }
  return BackupImportFile(titles);
}

/// Brings a profile backup of [format] up to [backupFormatVersion], as the
/// server's `BACKUP_FORMAT_UPGRADES` (server/backupFormat.ts) does, so the
/// rest of the import reads only the current shape. Run after the integrity
/// check, which is over the file as written.
Map<String, Object?> upgradeBackupFormat(
  Map<String, Object?> backup,
  int format,
) {
  var result = backup;
  for (var step = format + 1; step <= backupFormatVersion; step++) {
    result = _backupFormatUpgrades[step]!(result);
  }
  return result;
}

/// Step N turns a format N-1 backup into format N. Full backups restore
/// only on the server, so these cover profile backups.
final Map<int, Map<String, Object?> Function(Map<String, Object?>)>
_backupFormatUpgrades = {
  // Format 12 has no account: no `accountId` or `userId` on the
  // backup or its rows, and no `settings`. A backup from before profiles
  // chose their source list and Search for Matches has those only as
  // account settings, so they move onto its profile here.
  12: (backup) {
    final settings = backup['settings'];
    final result = <String, Object?>{
      for (final MapEntry(:key, :value) in backup.entries)
        if (key != 'userId' && key != 'accountId' && key != 'settings')
          key: value is List ? value.map(_withoutAccount).toList() : value,
    };
    final profile = result['profile'];
    if (profile is Map) {
      final legacy = settings is Map ? settings : const {};
      final enableAI = legacy['enableAI'];
      result['profile'] = {
        ..._withoutAccount(profile) as Map,
        'useHouseholdSources':
            profile['useHouseholdSources'] ??
            (legacy['householdSources'] == true ? 1 : 0),
        'searchForMatches':
            profile['searchForMatches'] ??
            (enableAI is bool ? (enableAI ? 1 : 0) : null),
      };
    }
    return result;
  },
  // Format 13 names the profile's device fields for who it belongs to:
  // `ownerKind`, `ownerDeviceId` and `ownerDeviceName` for `originKind`,
  // `originDeviceId` and `originDeviceName`.
  13: (backup) {
    final profile = backup['profile'];
    if (profile is! Map) return backup;
    const renamed = {
      'originKind': 'ownerKind',
      'originDeviceId': 'ownerDeviceId',
      'originDeviceName': 'ownerDeviceName',
    };
    return {
      ...backup,
      'profile': {
        for (final MapEntry(:key, :value) in profile.entries)
          renamed[key] ?? key: value,
      },
    };
  },
};

Object? _withoutAccount(Object? row) => row is Map
    ? ({...row}
        ..remove('userId')
        ..remove('accountId'))
    : row;

/// The backup with every show's and recommendation's media type read, or
/// null when one is not a media type.
Map<String, Object?>? _withMediaTypes(Map<String, Object?> backup) {
  List<Map<String, Object?>>? read(Object? rows) {
    final result = <Map<String, Object?>>[];
    for (final row in _list(rows)) {
      final mediaType = readMediaType(row['mediaType']);
      if (mediaType == null) return null;
      result.add({...row, 'mediaType': mediaType.name});
    }
    return result;
  }

  final shows = read(backup['shows']);
  final recommendations = read(backup['recommendations']);
  if (shows == null || recommendations == null) return null;
  return {
    ...backup,
    if (backup['shows'] is List) 'shows': shows,
    if (backup['recommendations'] is List) 'recommendations': recommendations,
  };
}

/// A profile backup's source lists, as the server reads them
/// (`backupSourceLists` in server/routes/dataIO.ts): `sources` is the list
/// the profile used, the household's while it used that (its row's
/// `useHouseholdSources`), and `ownSources` is then its own.
({List<Map<String, Object?>>? own, List<Map<String, Object?>>? household})
backupSourceLists(Map<String, Object?> backup) {
  final sources = _list(backup['sources']);
  final profile = backup['profile'];
  final flag = profile is Map ? profile['useHouseholdSources'] : null;
  final shared = flag == true || flag == 1;
  if (!shared) return (own: sources, household: null);
  return (
    own: backup['ownSources'] is List ? _list(backup['ownSources']) : null,
    household: sources,
  );
}

/// Where a restore writes each of the backup's lists, keeping the target's
/// choice of list, as the server's `restoreSourceLists`: the own list into
/// the profile's, the household list into the household's when the target
/// uses it ([householdScopeId], where this device keeps that list for it).
/// A target using its own list takes the household list when the
/// backup has no own list.
List<(String, List<Map<String, Object?>>)> restoreSourceLists(
  ({List<Map<String, Object?>>? own, List<Map<String, Object?>>? household})
  lists, {
  required String? householdScopeId,
  required String profileId,
}) {
  if (householdScopeId == null) {
    final own = lists.own ?? lists.household;
    return [if (own != null) (profileId, own)];
  }
  return [
    if (lists.own case final own?) (profileId, own),
    if (lists.household case final household?) (householdScopeId, household),
  ];
}

/// A backup's Search for Matches, as the server's `backupSearchForMatches`:
/// the profile row's.
bool? backupSearchForMatches(Map<String, Object?> backup) {
  final profile = backup['profile'];
  final flag = profile is Map ? profile['searchForMatches'] : null;
  return flag == null ? null : flag == true || flag == 1;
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
///   when the backup's copy is newer. A show without a TMDB id matches
///   by row id, then by title (`_matchHandEnteredTitles`).
/// - Sources match by name, ignoring case, and the profile's own wins.
///   "Same as" / "Provided by" links follow their source to its id here.
///   Each of the backup's lists goes to the list here that
///   [restoreSourceLists] picks.
/// - Recommendations match by TMDB id, or as shows do without one, and
///   friends by name ignoring case; matches are skipped.
/// - Recommender rows follow their show, recommendation and friend to the
///   row each matched or became (`mergeRecommenders`).
/// - Episode marks follow their show, and the newest edit of each wins.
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
  return database.transaction(() async {
    final mergeTime = now ?? DateTime.now().millisecondsSinceEpoch;
    backup = withoutSeasonZeroPositions(backup);
    final writer = _MergeWriter(database, profileId, uuid, mergeTime);
    final (showsAdded, showsUpdated) = await writer.mergeShows(
      _list(backup['shows']),
    );
    final profile = await SessionBootstrapService.storedProfile(
      database,
      profileId,
    );
    var sourcesAdded = 0;
    if (backup['type'] != DeviceBackupKind.showsOnly.type) {
      for (final (scopeId, rows) in restoreSourceLists(
        backupSourceLists(backup),
        householdScopeId: profile != null && profile.useHouseholdSources
            ? profile.sourceScopeId
            : null,
        profileId: profileId,
      )) {
        sourcesAdded += await writer.mergeSources(rows, scopeId);
      }
    }
    final recommendationsAdded = await writer.mergeRecommendations(
      _list(backup['recommendations']),
    );
    final friendsAdded = await writer.mergeContacts(_list(backup['contacts']));
    await writer.mergeRecommenders(_list(backup['recommenders']));
    await writer.mergeEpisodeMarks(_list(backup['episodeMarks']));
    return BackupMergeResult(
      showsAdded: showsAdded,
      showsUpdated: showsUpdated,
      sourcesAdded: sourcesAdded,
      recommendationsAdded: recommendationsAdded,
      friendsAdded: friendsAdded,
    );
  });
}

/// The web's Recommender Name when none is given.
const defaultImportRecommenderName = 'Imported Data';

/// What Import as Recommendations added or changed, for the message
/// afterwards.
class RecommendationImportResult {
  const RecommendationImportResult({this.added = 0, this.updated = 0});

  final int added;

  /// Recommendations that already existed and gained the recommender.
  final int updated;
}

/// Imports [backup]'s shows into [profileId] as recommendations from
/// [recommenderName], by the server's rules (the `recommendations` branch
/// of `POST /api/import`), held to the same result by the shared fixture
/// `test/fixtures/backup-recommendations.json`:
///
/// - A show without a TMDB id, or whose TMDB id is in the library, is
///   skipped.
/// - A show already recommended (same TMDB id) gets the name as a
///   recommender, unless it has them already.
/// - Anything else becomes a recommendation with the show's comments as
///   notes, recommended by the name.
/// - The name links to the friend when exactly one friend has it.
///
/// Each change is queued for sync like any other edit.
Future<RecommendationImportResult> importBackupAsRecommendations({
  required LocalDatabase database,
  required String profileId,
  required Map<String, Object?> backup,
  required String recommenderName,
  Uuid uuid = const Uuid(),
  int? now,
}) {
  final name = recommenderName.trim();
  final writer = _MergeWriter(
    database,
    profileId,
    uuid,
    now ?? DateTime.now().millisecondsSinceEpoch,
  );
  return database.transaction(
    () => writer.importAsRecommendations(
      _list(backup['shows']),
      name.isEmpty ? defaultImportRecommenderName : name,
    ),
  );
}

/// Replaces a device-only profile's data with [backup] by the server's
/// Replace rules (the `replace` branch of `POST /api/import`), held to the
/// same result by `expectedReplace` in `test/fixtures/backup-merge.json`:
/// a shows-only backup replaces the shows, a complete one also the
/// sources, recommendations and friends. Received records are left alone.
/// The caller restores the profile itself with [restoreBackupProfile].
///
/// The profile has never synced, or has stopped, so nothing needs
/// deleting elsewhere: the removed rows' queued changes are dropped, and
/// the restored rows are queued like any edit, ready for when the profile
/// is added to a server. A profile on a server restores through the
/// server instead (`SyncOrchestrator.replaceProfileOnServer`).
Future<BackupMergeResult> replaceProfileOnDevice({
  required LocalDatabase database,
  required String profileId,
  required Map<String, Object?> backup,
  Uuid uuid = const Uuid(),
  int? now,
}) => database.transaction(() async {
  await _eraseProfileData(
    database: database,
    profileId: profileId,
    showsOnly: backup['type'] == 'mytv-backup-shows',
  );
  // Into an empty profile, the merge rules add every row, folding a second
  // same-named source into the first as the server's Replace does.
  return mergeBackupIntoProfile(
    database: database,
    profileId: profileId,
    backup: backup,
    uuid: uuid,
    now: now,
  );
});

/// The part of a device-only profile's Replace that restores the profile
/// itself, as the server's does: Search for Matches from any complete
/// backup, and the name and picture from a backup of this same profile, so
/// another profile's backup does not rename this one. A picture field that
/// breaks the rules (an edited file) is dropped rather than refusing the
/// restore, and a backup with no color keeps the profile's.
Future<void> restoreBackupProfile({
  required SessionBootstrapService sessions,
  required String profileId,
  required Map<String, Object?> backup,
}) async {
  if (backup['type'] == DeviceBackupKind.showsOnly.type) return;
  final searchForMatches = backupSearchForMatches(backup);
  if (searchForMatches != null) {
    await sessions.saveLocalSearchForMatches(profileId, searchForMatches);
  }

  final restored = backup['profile'];
  if (restored is! Map || restored['id'] != profileId) return;
  final current = await SessionBootstrapService.storedProfile(
    sessions.database,
    profileId,
  );
  final name = restored['name'];
  if (current == null || name is! String || name.trim().isEmpty) return;
  final initials = restored['initials'];
  final color = restored['color'];
  await sessions.updateLocalProfile(
    profileId: profileId,
    name: name,
    initials: initials is String && profileInitialsFit(initials)
        ? normalizeProfileInitials(initials)
        : null,
    color:
        (color is String ? normalizeProfileColor(color) : null) ??
        current.color,
    private: current.private,
  );
}

/// Delete All My Data for a device-only profile, as the server's
/// `DELETE /api/data`: the profile's shows, sources, recommendations and
/// friends go, and their queued changes with them. Received records and
/// the profile's name and picture are left alone, and so is the household
/// source list, unlike on the server: a profile kept on one device does not
/// clear it for everyone using it, nor does Replace. A profile
/// on a server deletes through the server instead
/// (`SyncOrchestrator.deleteProfileDataOnServer`).
Future<void> deleteProfileDataOnDevice({
  required LocalDatabase database,
  required String profileId,
}) => database.transaction(
  () => _eraseProfileData(
    database: database,
    profileId: profileId,
    showsOnly: false,
  ),
);

/// The erase step shared by device Replace and Delete All My Data. The
/// profile is only on this device, so dropping the queued changes for the
/// removed rows is all the sync side needs.
Future<void> _eraseProfileData({
  required LocalDatabase database,
  required String profileId,
  required bool showsOnly,
}) async {
  final erased = {
    'show': 'shows',
    if (!showsOnly) ...{
      'source': 'sources',
      'recommendation': 'recommendations',
      'contact': 'contacts',
    },
  };
  final queued = await database.getQueuedOperations(
    profileId: profileId,
    limit: null,
    entityTypes: {...erased.keys, ...erased.values},
  );
  await database.markOperationsApplied([
    for (final item in queued) item.operationId,
  ]);
  await database.purgeAppliedOperations(profileId: profileId);
  for (final table in erased.values) {
    await database.deleteProfileRows(table: table, profileId: profileId);
  }
  // The deletes took the erased rows' recommenders (the database's
  // triggers); their queued creates go too. Those of rows that stay, such
  // as a recommendation's in a shows-only Replace, are kept.
  final kept = {
    for (final row in await database.getRecommenders(profileId: profileId))
      row.id,
    for (final mark in await database.getEpisodeMarks(profileId: profileId))
      mark.id,
  };
  final orphaned = await database.getQueuedOperations(
    profileId: profileId,
    limit: null,
    entityTypes: {'recommender', 'episode_mark'},
  );
  await database.markOperationsApplied([
    for (final item in orphaned)
      if (!kept.contains(item.entityId)) item.operationId,
  ]);
  await database.purgeAppliedOperations(profileId: profileId);
}

class _MergeWriter {
  _MergeWriter(this.database, this.profileId, this.uuid, this.now);

  final LocalDatabase database;
  final String profileId;
  final Uuid uuid;
  final int now;

  /// Each backup show, recommendation and friend id's id here: the row it
  /// was added as, or the profile's row it matched. Recommender rows name
  /// their parent and friend by them.
  final _idsHere = <String, Map<String, String>>{
    'show': {},
    'recommendation': {},
    'contact': {},
  };

  void _mapId(String kind, Object? backupId, String id) {
    if (backupId is String) _idsHere[kind]![backupId] = id;
  }

  Future<(int, int)> mergeShows(List<Map<String, Object?>> rows) async {
    // By media type and TMDB id together (`tmdbTitleKey`).
    final byTmdbTitle = <String, LocalShow>{};
    final shows = await database.getShows(profileId: profileId);
    for (final show in shows) {
      final key = tmdbTitleKey(
        ShowPayloadHelper.extractMediaTypeFromShow(show),
        ShowPayloadHelper.extractTmdbIdFromShow(show),
      );
      if (key != null) byTmdbTitle[key] = show;
    }
    final handEnteredMatches = _matchHandEnteredTitles(
      rows,
      shows,
      idOf: (show) => show.id,
      titleOf: ShowPayloadHelper.titleKeyOfShow,
    );
    var added = 0;
    var updated = 0;
    for (final row in rows) {
      final title = ShowPayloadHelper.asStringValue(row['title']);
      if (title == null) continue;
      final key = tmdbTitleKey(
        ShowPayloadHelper.mediaTypeOf(row),
        ShowPayloadHelper.asIntValue(row['tmdbId']),
      );
      final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
      final existing = key == null ? handEnteredMatches[row] : byTmdbTitle[key];
      if (existing != null) {
        _mapId('show', row['id'], existing.id);
        if (updatedAt > existing.updatedAt) {
          await _updateShow(existing, row, updatedAt);
          updated++;
        }
        continue;
      }
      final show = await _addShow(row, title, updatedAt);
      _mapId('show', row['id'], show.id);
      if (key != null) byTmdbTitle[key] = show;
      added++;
    }
    return (added, updated);
  }

  /// Pairs the backup's shows (or recommendations) that have no TMDB id
  /// with the [profileRows], so merging the same backup again updates or skips
  /// them instead of adding copies. A backup restored into the profile it came
  /// from keeps its row ids, so those match first, a row since matched by Find
  /// on TMDB included; any left over match by title, ignoring case and
  /// surrounding spaces, among rows of the same media type that have no TMDB
  /// id. Each profile row pairs at most once, so two sharing a title stay two.
  /// The server's `matchHandEnteredTitles` in
  /// `server/routes/dataIO.ts`.
  Map<Map<String, Object?>, T> _matchHandEnteredTitles<T>(
    List<Map<String, Object?>> rows,
    List<T> profileRows, {
    required String Function(T) idOf,
    required TitleKey Function(T) titleOf,
  }) {
    final unmatched = [
      for (final row in rows)
        if (ShowPayloadHelper.asIntValue(row['tmdbId']) == null) row,
    ];
    final available = [
      for (final here in profileRows)
        (id: idOf(here), key: titleOf(here), row: here),
    ];
    final matches = Map<Map<String, Object?>, T>.identity();
    void pair(
      bool Function(Map<String, Object?> row, ({String id, TitleKey key}) here)
      isMatch,
    ) {
      for (final row in unmatched) {
        if (matches.containsKey(row)) continue;
        final index = available.indexWhere(
          (here) =>
              ShowPayloadHelper.mediaTypeOf(row) == here.key.mediaType &&
              isMatch(row, (id: here.id, key: here.key)),
        );
        if (index >= 0) matches[row] = available.removeAt(index).row;
      }
    }

    String titleKey(String? title) => (title ?? '').trim().toLowerCase();
    pair((row, here) => row['id'] == here.id);
    pair(
      (row, here) =>
          here.key.tmdbId == null &&
          titleKey(ShowPayloadHelper.asStringValue(row['title'])) ==
              titleKey(here.key.title),
    );
    return matches;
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
  /// service stay. Its title's details are offered to the title, which is
  /// no edit of the show.
  Future<void> _updateShow(
    LocalShow show,
    Map<String, Object?> row,
    int updatedAt,
  ) async {
    final existingPayload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final tmdbId = ShowPayloadHelper.extractTmdbIdFromShow(show);
    if (tmdbId != null) {
      await database.offerTitleDetails(
        ShowPayloadHelper.extractMediaTypeFromShow(show),
        tmdbId,
        row,
      );
    }
    final updates = <String, Object?>{
      'currentSeason': ShowPayloadHelper.asIntValue(row['currentSeason']),
      'currentEpisode': ShowPayloadHelper.asIntValue(row['currentEpisode']),
      'rating': row['rating'],
      'suggestToOthers':
          ShowPayloadHelper.asBoolValue(row['suggestToOthers']) ?? false,
      'comments': row['comments'],
      'lastWatchedAt': row['lastWatchedAt'],
      'lastAcknowledgedEpisode': row['lastAcknowledgedEpisode'],
      'watchingSpecials':
          ShowPayloadHelper.asBoolValue(row['watchingSpecials']) ?? false,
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
    // Only what the backup changed is sent, as for any show edit; a
    // progress change carries the version it was based on.
    final operation = ShowPayloadHelper.showUpdateOperation(
      before: existingPayload,
      after: payload,
    );
    if (operation == null) return;
    if (operation.containsKey('currentEpisode')) {
      payload['progressVersion'] =
          (ShowPayloadHelper.asIntValue(existingPayload['progressVersion']) ??
              1) +
          1;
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
    await _enqueue('show', show.id, 'update', operation);
  }

  /// Merges [rows] into the list kept under [scopeId]: the profile's own,
  /// or the household's.
  Future<int> mergeSources(
    List<Map<String, Object?>> rows,
    String scopeId,
  ) async {
    final idByName = <String, String>{
      for (final source in await database.getSources(profileId: scopeId))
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
        await _addSource(row, scopeId, id, sameAs, providedBy);
        known.add(id);
      }
      pending.removeWhere((p) => batch.any((b) => b.$2 == p.$2));
    }
    return toAdd.length;
  }

  Future<void> _addSource(
    Map<String, Object?> row,
    String scopeId,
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
      'profileId': scopeId,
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
        profileId: scopeId,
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
    await _enqueue('source', id, 'create', payload, queueId: scopeId);
  }

  /// The first recommendation with each TMDB title (`tmdbTitleKey`), as
  /// the server's lookup takes one.
  Future<Map<String, String>> _recommendationIdsByTmdbTitle() async {
    final ids = <String, String>{};
    for (final rec in await database.getRecommendations(profileId: profileId)) {
      final raw = ShowPayloadHelper.decodeObjectMap(rec.rawJson);
      final key = tmdbTitleKey(
        ShowPayloadHelper.mediaTypeOf(raw),
        ShowPayloadHelper.asIntValue(raw['tmdbId']),
      );
      if (key != null) ids.putIfAbsent(key, () => rec.id);
    }
    return ids;
  }

  Future<int> mergeRecommendations(List<Map<String, Object?>> rows) async {
    final idByTmdbTitle = await _recommendationIdsByTmdbTitle();
    final handEnteredMatches = _matchHandEnteredTitles(
      rows,
      await database.getRecommendations(profileId: profileId),
      idOf: (rec) => rec.id,
      titleOf: (rec) {
        final raw = ShowPayloadHelper.decodeObjectMap(rec.rawJson);
        return (
          title: rec.title,
          mediaType: ShowPayloadHelper.mediaTypeOf(raw),
          tmdbId: ShowPayloadHelper.asIntValue(raw['tmdbId']),
        );
      },
    );
    var added = 0;
    for (final row in rows) {
      final title = ShowPayloadHelper.asStringValue(row['title']);
      if (title == null) continue;
      final mediaType = ShowPayloadHelper.mediaTypeOf(row);
      final tmdbId = ShowPayloadHelper.asIntValue(row['tmdbId']);
      final key = tmdbTitleKey(mediaType, tmdbId);
      final existingId = key == null
          ? handEnteredMatches[row]?.id
          : idByTmdbTitle[key];
      if (existingId != null) {
        _mapId('recommendation', row['id'], existingId);
        continue;
      }
      final id = uuid.v4();
      _mapId('recommendation', row['id'], id);
      if (key != null) idByTmdbTitle[key] = id;
      final notes = ShowPayloadHelper.asStringValue(row['notes']);
      final service = ShowPayloadHelper.asStringValue(row['service']);
      final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
      final tmdbData = _decodedJson(row['tmdbData']);
      final payload = <String, Object?>{
        'id': id,
        'profileId': profileId,
        'title': title,
        'notes': notes,
        'service': service,
        'mediaType': mediaType.name,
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

  Future<RecommendationImportResult> importAsRecommendations(
    List<Map<String, Object?>> rows,
    String recommenderName,
  ) async {
    final libraryTmdbTitles = <String>{
      for (final show in await database.getShows(profileId: profileId))
        ?tmdbTitleKey(
          ShowPayloadHelper.extractMediaTypeFromShow(show),
          ShowPayloadHelper.extractTmdbIdFromShow(show),
        ),
    };
    final byTmdbTitle = await _recommendationIdsByTmdbTitle();
    // The name means a friend when exactly one friend has it, as on the
    // server.
    final friend = matchFriendByName(
      recommenderName,
      await database.getContacts(profileId: profileId),
      (contact) => contact.name,
    );
    final recommenders = RecommenderRows(database: database, uuid: uuid);
    Future<bool> addRecommender(String recommendationId) async =>
        await recommenders.add(
          profileId: profileId,
          parentKind: 'recommendation',
          parentId: recommendationId,
          contactId: friend?.id,
          name: recommenderName,
          createdAt: now,
          changedAt: now,
        ) !=
        null;

    var added = 0;
    var updated = 0;
    for (final row in rows) {
      final mediaType = ShowPayloadHelper.mediaTypeOf(row);
      final tmdbId = ShowPayloadHelper.asIntValue(row['tmdbId']);
      final key = tmdbTitleKey(mediaType, tmdbId);
      final title = ShowPayloadHelper.asStringValue(row['title']);
      if (tmdbId == null || key == null || title == null) continue;
      if (libraryTmdbTitles.contains(key)) continue;
      final existing = byTmdbTitle[key];
      if (existing != null) {
        if (await addRecommender(existing)) updated++;
        continue;
      }
      final id = await _addRecommendation(row, title, mediaType, tmdbId);
      byTmdbTitle[key] = id;
      await addRecommender(id);
      added++;
    }
    return RecommendationImportResult(added: added, updated: updated);
  }

  /// As the server's import: no TMDB details are copied from the show, so
  /// the card fetches them as for any new recommendation.
  Future<String> _addRecommendation(
    Map<String, Object?> row,
    String title,
    MediaType mediaType,
    int tmdbId,
  ) async {
    final id = uuid.v4();
    final notes = ShowPayloadHelper.asStringValue(row['comments']) ?? '';
    final service = ShowPayloadHelper.asStringValue(row['service']);
    final payload = <String, Object?>{
      'id': id,
      'profileId': profileId,
      'title': title,
      'notes': notes,
      'service': service,
      'mediaType': mediaType.name,
      'tmdbId': tmdbId,
      'posterUrl': ?ShowPayloadHelper.asStringValue(row['posterUrl']),
      'createdAt': now,
      'updatedAt': now,
    };
    await database.upsertRecommendation(
      LocalRecommendation(
        id: id,
        profileId: profileId,
        title: title,
        updatedAt: now,
        notes: notes,
        service: service,
        rawJson: jsonEncode(payload),
      ),
    );
    await _enqueue('recommendation', id, 'create', payload);
    return id;
  }

  Future<int> mergeContacts(List<Map<String, Object?>> rows) async {
    final contactsHere = await database.getContacts(profileId: profileId);
    final idsHere = {for (final contact in contactsHere) contact.id};
    final idByName = <String, String>{
      for (final contact in contactsHere)
        contact.name.toLowerCase(): contact.id,
    };
    var added = 0;
    for (final row in rows) {
      final name = ShowPayloadHelper.asStringValue(row['name']);
      if (name == null) continue;
      // A friend matches its own row first, so one renamed here since the
      // backup is not added again under its old name.
      final backupId = ShowPayloadHelper.asStringValue(row['id']);
      final existingId = idsHere.contains(backupId)
          ? backupId
          : idByName[name.toLowerCase()];
      if (existingId != null) {
        _mapId('contact', row['id'], existingId);
        continue;
      }
      final id = uuid.v4();
      _mapId('contact', row['id'], id);
      idByName[name.toLowerCase()] = id;
      // Backups from before friends belonged to a profile kept the
      // friend's id in `profileId`, as the server's import allows for.
      // Unlike the server's import, this does not drop a link to the
      // profile itself: neither app lets a profile add itself as a friend,
      // so only an edited backup could carry one. The server saves that
      // friend by name alone, and the device keeps the link until it next
      // pulls the friend.
      final friendProfileId = ShowPayloadHelper.asStringValue(
        row.containsKey('friendProfileId')
            ? row['friendProfileId']
            : row['profileId'],
      );
      final updatedAt = ShowPayloadHelper.asIntValue(row['updatedAt']) ?? now;
      final payload = <String, Object?>{
        'id': id,
        'profileId': profileId,
        'name': name,
        'friendProfileId': friendProfileId,
        'updatedAt': updatedAt,
      };
      await database.upsertContact(
        LocalContact(
          id: id,
          profileId: profileId,
          name: name,
          updatedAt: updatedAt,
          friendProfileId: friendProfileId,
          rawJson: jsonEncode(payload),
        ),
      );
      await _enqueue('contact', id, 'create', payload);
      added++;
    }
    return added;
  }

  /// The backup's recommender rows, by the server's rules
  /// (`restoreRecommenders` in server/routes/dataIO.ts): each points at its
  /// parent's and friend's ids after the merge, and one whose parent the
  /// merge left out is dropped. A friend the backup does not carry, as in a
  /// shows-only backup, stays linked when the profile still has them and is
  /// otherwise left as the name. The id is derived again, because the
  /// parent's may have changed, unless nothing it names moved, and a row
  /// the profile already has is left alone.
  Future<void> mergeRecommenders(List<Map<String, Object?>> rows) async {
    final recommenders = RecommenderRows(database: database, uuid: uuid);
    for (final row in rows) {
      final kind = row['parentKind'];
      final backupParentId = ShowPayloadHelper.asStringValue(row['parentId']);
      final name = row['name'];
      if (kind is! String ||
          !recommenderParentKinds.contains(kind) ||
          backupParentId == null ||
          name is! String) {
        continue;
      }
      final parentId = _idsHere[kind]![backupParentId];
      if (parentId == null) continue;
      final backupContactId = ShowPayloadHelper.asStringValue(row['contactId']);
      final contactId = backupContactId == null
          ? null
          : _idsHere['contact']![backupContactId] ?? backupContactId;
      final backupId = row['id'];
      final keepsId =
          backupId is String &&
          parentId == backupParentId &&
          contactId == backupContactId;
      await recommenders.add(
        profileId: profileId,
        parentKind: kind,
        parentId: parentId,
        contactId: contactId,
        name: name,
        createdAt: ShowPayloadHelper.asIntValue(row['createdAt']),
        changedAt: now,
        id: keepsId ? backupId : null,
      );
    }
  }

  /// The backup's episode marks, by the server's rules (`restoreEpisodeMarks`
  /// in server/routes/dataIO.ts).
  Future<void> mergeEpisodeMarks(List<Map<String, Object?>> rows) async {
    final marks = EpisodeMarks(database: database, uuid: uuid);
    for (final row in rows) {
      final showId = _idsHere['show']![row['showId']];
      if (showId == null) continue;
      final mark = LocalEpisodeMark.read(
        row,
        profileId: profileId,
        showId: showId,
      );
      if (mark != null) await marks.store(mark, changedAt: now);
    }
  }

  Future<void> _enqueue(
    String entityType,
    String entityId,
    String action,
    Map<String, Object?> payload, {
    String? queueId,
  }) {
    return database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: uuid.v4(),
        profileId: queueId ?? profileId,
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
