// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../local/local_models.dart';
import '../session/session_models.dart';
import '../shows/show_payload_helper.dart';

/// The backup document's own version, which must equal the server's
/// `BACKUP_FORMAT_VERSION` (server/backupFormat.ts) so a device backup
/// restores wherever a server backup does. The shared fixture
/// test/fixtures/backup-export.json holds both sides to it.
const backupFormatVersion = 11;

/// The oldest format a device restores. Format 3 changed only household
/// sends, which a full backup alone carries and which a device does not
/// restore, so a format 2 profile backup reads as format 3. Format 4 rates
/// shows out of 3, and restore maps older ratings (`readImportFile`).
/// Format 5 changed only a full backup's recommender links, so an older
/// profile backup reads as format 5. Format 6 makes recommenders kept as
/// text into rows, and restore converts older ones (`readImportFile`).
const oldestRestorableBackupFormat = 2;

/// What a device can back up: the active profile's view of its data, in the
/// server's `mytv-backup-all` / `mytv-backup-shows` format. A server-wide
/// `mytv-backup-full` needs every profile, which only the server has.
enum DeviceBackupKind {
  /// Shows, sources, recommendations, friends, recommenders, profile and
  /// settings.
  profile('mytv-backup-all'),

  /// Shows, their recommenders, and settings.
  showsOnly('mytv-backup-shows');

  const DeviceBackupKind(this.type);

  final String type;
}

/// The data a device backup is built from.
class DeviceBackupInput {
  const DeviceBackupInput({
    required this.session,
    required this.profile,
    required this.shareSecret,
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    required this.recommenders,
    this.episodeMarks = const [],
    required this.schemaVersion,
    required this.exportedAt,
  });

  final SessionBootstrapResult session;
  final AppProfile profile;
  final String? shareSecret;
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final List<LocalRecommendation> recommendations;
  final List<LocalContact> contacts;
  final List<LocalRecommender> recommenders;
  final List<LocalEpisodeMark> episodeMarks;

  /// This device's database schema. Written for diagnosis only, as on the
  /// server; import does not read it, and the numbering is Flutter's own.
  final int schemaVersion;

  /// Epoch milliseconds.
  final int exportedAt;
}

/// Builds a backup the server's import accepts, with the same fields as the
/// server's export of the same profile. The device stores some fields
/// differently (TMDB data as an object, flags as booleans), so every row is
/// rebuilt in the server's shape rather than copied.
Future<Map<String, Object?>> buildDeviceBackup(
  DeviceBackupKind kind,
  DeviceBackupInput input,
) async {
  final session = input.session;
  final accountId = session.accountId;
  final profileId = input.profile.id;
  final connected = session.instanceId.isNotEmpty;
  final full = kind == DeviceBackupKind.profile;
  final settings = session.accountSettings;

  final payload = <String, Object?>{
    'type': kind.type,
    'backupFormat': backupFormatVersion,
    'schemaVersion': input.schemaVersion,
    'exportedAt': input.exportedAt,
    // The server that knows this profile, so a restore elsewhere can warn.
    // A profile only on this device has none.
    'instanceId': connected ? session.instanceId : null,
    'serverName': connected ? session.serverName : null,
    'mdnsName': connected ? session.mdnsName : null,
    'userId': profileId,
    'accountId': accountId,
    'profileId': profileId,
    'shows': [for (final show in input.shows) serverShowRow(show, accountId)],
    'sources': full
        ? [
            for (final source in input.sources)
              serverSourceRow(source, accountId),
          ]
        : const <Object?>[],
    'recommendations': full
        ? [
            for (final rec in input.recommendations)
              serverRecommendationRow(rec, accountId),
          ]
        : const <Object?>[],
    'contacts': full
        ? [
            for (final contact in input.contacts)
              serverContactRow(contact, accountId),
          ]
        : const <Object?>[],
    // A shows-only backup carries the shows' own, as the server's does.
    'recommenders': [
      for (final row in input.recommenders)
        if (full || row.parentKind == 'show')
          serverRecommenderRow(row, accountId),
    ],
    'episodeMarks': [
      for (final mark in input.episodeMarks)
        {...mark.toRow(), 'userId': accountId},
    ],
    'profile': full
        ? {
            'id': profileId,
            'accountId': accountId,
            'name': input.profile.name,
            'initials': input.profile.initials,
            'color': input.profile.color,
            'originKind': input.profile.originKind,
            'originDeviceId': input.profile.originDeviceId,
            'originDeviceName': input.profile.originDeviceName,
            'createdAt': null,
            'shareSecret': input.shareSecret,
          }
        : null,
    'settings': {
      'householdSources': settings.householdSources,
      'enableAI': settings.enableAI,
      'showRecommendations': settings.showRecommendations,
    },
  };
  return {...payload, 'integrityHash': await backupIntegrityHash(payload)};
}

/// The web's backup file name, `mytv-backup[-mdns]-SCOPE-CONTENT-DATE.json`,
/// where SCOPE is the profile's name or `full` and CONTENT is `complete` or
/// `showsonly`.
String backupFileName({
  required String? mdnsName,
  required String scope,
  required bool showsOnly,
  required DateTime now,
}) {
  return '${['mytv-backup', if (mdnsName != null && mdnsName.isNotEmpty) _fileNamePart(mdnsName), _fileNamePart(scope), showsOnly ? 'showsonly' : 'complete', _calendarDate(now)].join('-')}.json';
}

/// The web's name for an Export as Recommendations file.
String recommendationsFileName(DateTime now) =>
    'mytv-recommendations-${_calendarDate(now)}.json';

String _fileNamePart(String value) {
  final cleaned = value
      .replaceAll(RegExp(r'[^a-zA-Z0-9_]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return cleaned.isEmpty ? 'mytv' : cleaned;
}

/// Today in local time, as `YYYY-MM-DD`.
String _calendarDate(DateTime now) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)}';
}

/// A show as the server's `shows` table holds it.
Map<String, Object?> serverShowRow(LocalShow show, String accountId) {
  final p = ShowPayloadHelper.decodeObjectMap(show.rawJson);
  return {
    'id': show.id,
    'userId': accountId,
    'profileId': show.profileId,
    'title': show.title,
    'service': show.service,
    'mediaType': ShowPayloadHelper.mediaTypeOf(p).name,
    'tmdbId': ShowPayloadHelper.asIntValue(p['tmdbId']),
    'currentSeason': ShowPayloadHelper.asIntValue(p['currentSeason']) ?? 1,
    'currentEpisode': ShowPayloadHelper.asIntValue(p['currentEpisode']) ?? 0,
    'progressVersion': ShowPayloadHelper.asIntValue(p['progressVersion']) ?? 1,
    'status': show.status,
    'posterUrl': ShowPayloadHelper.asStringValue(p['posterUrl']),
    'nextEpisodeReleaseDate': ShowPayloadHelper.asStringValue(
      p['nextEpisodeReleaseDate'],
    ),
    'lastAiredDate': ShowPayloadHelper.asStringValue(p['lastAiredDate']),
    'totalSeasons': ShowPayloadHelper.asIntValue(p['totalSeasons']),
    'totalEpisodes': ShowPayloadHelper.asIntValue(p['totalEpisodes']),
    'tmdbData': _jsonText(p['tmdbData']),
    'isArchived': show.isArchived ? 1 : 0,
    'lastAcknowledgedEpisode': ShowPayloadHelper.asStringValue(
      p['lastAcknowledgedEpisode'],
    ),
    'rating': ShowPayloadHelper.asIntValue(p['rating']),
    'suggestToOthers':
        ShowPayloadHelper.asBoolValue(p['suggestToOthers']) ?? false ? 1 : 0,
    'comments': ShowPayloadHelper.asStringValue(p['comments']),
    'lastWatchedAt': ShowPayloadHelper.asIntValue(p['lastWatchedAt']),
    // The server's column cannot be empty; a row made on the device before
    // it kept a creation time uses its last change.
    'createdAt': ShowPayloadHelper.asIntValue(p['createdAt']) ?? show.updatedAt,
    'updatedAt': show.updatedAt,
    'availableSince': ShowPayloadHelper.asIntValue(p['availableSince']),
    'watchingSpecials':
        ShowPayloadHelper.asBoolValue(p['watchingSpecials']) ?? false ? 1 : 0,
  };
}

/// A source as the server's `sources` table holds it.
Map<String, Object?> serverSourceRow(LocalSource source, String accountId) {
  return {
    'id': source.id,
    'userId': accountId,
    'profileId': source.profileId,
    'name': source.name,
    'type': source.type,
    'isActive': source.isActive ? 1 : 0,
    'networkName': source.networkName,
    'aliasForSourceId': source.aliasForSourceId,
    'providedBySourceId': source.providedBySourceId,
    'suspendedAt': source.suspendedAt,
    'detailsVersion': source.detailsVersion,
    'availabilityVersion': source.availabilityVersion,
    'relationshipVersion': source.relationshipVersion,
    'updatedAt': source.updatedAt,
  };
}

/// A recommendation as the server's `recommendations` table holds it.
Map<String, Object?> serverRecommendationRow(
  LocalRecommendation rec,
  String accountId,
) {
  final p = ShowPayloadHelper.decodeObjectMap(rec.rawJson);
  return {
    'id': rec.id,
    'userId': accountId,
    'profileId': rec.profileId,
    'title': rec.title,
    'notes': rec.notes,
    'service': rec.service,
    'mediaType': ShowPayloadHelper.mediaTypeOf(p).name,
    'tmdbId': ShowPayloadHelper.asIntValue(p['tmdbId']),
    'posterUrl': ShowPayloadHelper.asStringValue(p['posterUrl']),
    'tmdbData': _jsonText(p['tmdbData']),
    'createdAt': ShowPayloadHelper.asIntValue(p['createdAt']) ?? rec.updatedAt,
    'updatedAt': rec.updatedAt,
  };
}

/// A friend as the server's `contacts` table holds it.
Map<String, Object?> serverContactRow(LocalContact contact, String accountId) {
  return {
    'id': contact.id,
    'userId': accountId,
    'profileId': contact.profileId,
    'name': contact.name,
    'friendProfileId': contact.friendProfileId,
    'secret': contact.secret,
    'updatedAt': contact.updatedAt,
  };
}

/// A recommender row as the server's `recommenders` table holds it.
Map<String, Object?> serverRecommenderRow(
  LocalRecommender row,
  String accountId,
) {
  return {...row.toRow(), 'userId': accountId};
}

/// The server keeps TMDB data as JSON text; the device may hold it decoded.
String? _jsonText(Object? value) {
  if (value == null) return null;
  if (value is String) return value.isEmpty ? null : value;
  return jsonEncode(value);
}

/// SHA-256 (hex) of [payload]'s canonical JSON, as the server's
/// `computeIntegrityHash`: keys sorted at every level, array order kept,
/// numbers and strings written the way JavaScript's `JSON.stringify`
/// writes them. Any reader that re-serializes the file gets the same hash.
Future<String> backupIntegrityHash(Map<String, Object?> payload) async {
  final digest = await Sha256().hash(utf8.encode(canonicalJson(payload)));
  return digest.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// [value] as the server's `canonicalJson` writes it.
String canonicalJson(Object? value) {
  final out = StringBuffer();
  _writeCanonical(out, value);
  return out.toString();
}

void _writeCanonical(StringBuffer out, Object? value) {
  switch (value) {
    case null:
      out.write('null');
    case bool():
      out.write(value ? 'true' : 'false');
    case int():
      out.write(value);
    case double():
      out.write(_jsNumber(value));
    case String():
      out.write(jsonEncode(value));
    case List():
      out.write('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) out.write(',');
        _writeCanonical(out, value[i]);
      }
      out.write(']');
    case Map():
      // The server round-trips through JSON first, which drops undefined
      // fields; Dart has no undefined, and null fields stay, as there.
      final keys = value.keys.map((key) => key as String).toList()..sort();
      out.write('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) out.write(',');
        out.write(jsonEncode(keys[i]));
        out.write(':');
        _writeCanonical(out, value[keys[i]]);
      }
      out.write('}');
    default:
      throw ArgumentError.value(value, 'value', 'not JSON');
  }
}

/// JavaScript prints a whole-number double without a fraction (`4`, not
/// `4.0`), and NaN and infinities as null. Whole numbers past 2^53 can
/// differ in their last digits; backups hold none.
String _jsNumber(double value) {
  if (!value.isFinite) return 'null';
  if (value == value.truncateToDouble() && value.abs() < 9007199254740992) {
    return value.toInt().toString();
  }
  return value.toString();
}
