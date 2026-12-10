// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../backup/backup_export.dart';
import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';

// Share codes, ported from server/services/share.ts so Flutter can build and
// read codes offline.
// - The message is the server's, byte for byte: a code from either client
//   reads in the other. test/fixtures/share-bundle.json holds both to the same
//   text, so change the format there first.
// - Field order in the JSON maps matches the server's `JSON.stringify` output.
//   The integrity hash does not depend on it, but the shared text does.
// - The readable lines are for a friend without MyTV; the armored block is
//   what is imported. Why nothing is signed or encrypted is in
//   server/services/share.ts.

const String _beginMarker = '-----BEGIN MYTV BUNDLE-----';
const String _endMarker = '-----END MYTV BUNDLE-----';
const String shareCodeType = 'mytv-recommendations-file';
const int shareCodeVersion = 2;

// Chat apps often turn the markers' dashes into em or en dashes, so accept
// any of the three, as the server does.
final RegExp _beginPattern = RegExp(r'[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}');
final RegExp _endPattern = RegExp(r'[-—–]{5}END MYTV BUNDLE[-—–]{5}');
final RegExp _whitespace = RegExp(r'\s+');

/// The armored block's payload in pasted text: what is between the first
/// BEGIN marker and the first END marker after it, without the line breaks
/// and spaces chat apps add. Null when there is no block. Follows
/// `findArmoredBlock` in src/lib/bundleUtils.ts, which says why the markers
/// are found first rather than matching the whole block with one pattern
/// (that pattern froze the app on a long run of spaces). A payload that is
/// not base64 is refused by `base64Decode`.
String? _armoredPayload(String text) {
  final begin = _beginPattern.firstMatch(text);
  if (begin == null) return null;
  final end = text.indexOf(_endPattern, begin.end);
  if (end == -1) return null;
  return text.substring(begin.end, end).replaceAll(_whitespace, '');
}

class ShareBundleShow {
  const ShareBundleShow({
    required this.title,
    required this.mediaType,
    this.service,
    this.tmdbId,
    this.posterUrl,
  });

  /// The fields the server's `/api/share/bundle` puts in a code. The
  /// poster is passed on as stored, as the server does; the receiver
  /// resolves it.
  factory ShareBundleShow.fromLocalShow(LocalShow show) {
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    return ShareBundleShow(
      title: show.title,
      service: show.service,
      mediaType: ShowPayloadHelper.mediaTypeOf(payload),
      tmdbId: ShowPayloadHelper.extractTmdbIdFromShow(show),
      posterUrl: ShowPayloadHelper.asStringValue(payload['posterUrl']),
    );
  }

  /// A show without a media type is TV. One that is not a media type throws
  /// [UnreadableShareException], so the code is refused rather than a title
  /// imported as the wrong kind, as the server refuses it.
  factory ShareBundleShow.fromJson(Map<String, Object?> json) {
    final mediaType = readMediaType(json['mediaType']);
    if (mediaType == null) throw const UnreadableShareException();
    return ShareBundleShow(
      title: (json['title'] as String?)?.trim() ?? '',
      service: _nonEmptyString(json['service']),
      mediaType: mediaType,
      tmdbId: ShowPayloadHelper.asIntValue(json['tmdbId']),
      posterUrl: _nonEmptyString(json['posterUrl']),
    );
  }

  final String title;
  final String? service;
  final MediaType mediaType;
  final int? tmdbId;
  final String? posterUrl;

  TitleKey get titleKey => (title: title, mediaType: mediaType, tmdbId: tmdbId);

  Map<String, Object?> toJson() => {
    'title': title,
    'service': service,
    'mediaType': mediaType.name,
    'tmdbId': tmdbId,
    'posterUrl': posterUrl,
  };
}

/// What a share code holds besides its sender's profile id.
class ShareBundle {
  const ShareBundle({
    required this.senderName,
    required this.shows,
    required this.timestamp,
  });

  /// Shows without a title are dropped: there is nothing to recommend.
  factory ShareBundle.fromJson(Map<String, Object?> json) {
    final shows = json['shows'];
    return ShareBundle(
      senderName: _nonEmptyString(json['senderName']) ?? 'A Friend',
      shows: [
        if (shows is List)
          for (final show in shows.whereType<Map>())
            ShareBundleShow.fromJson(show.cast<String, Object?>()),
      ].where((show) => show.title.isNotEmpty).toList(),
      timestamp: ShowPayloadHelper.asIntValue(json['timestamp']) ?? 0,
    );
  }

  final String senderName;
  final List<ShareBundleShow> shows;

  /// Epoch milliseconds.
  final int timestamp;
}

/// A share code's JSON, as the server's `buildShareCode` writes it, with its
/// integrity hash.
Future<Map<String, Object?>> buildShareCode({
  required String senderId,
  required ShareBundle bundle,
}) async {
  final content = <String, Object?>{
    'type': shareCodeType,
    'v': shareCodeVersion,
    'senderId': senderId,
    'senderName': bundle.senderName,
    'shows': [for (final show in bundle.shows) show.toJson()],
    'timestamp': bundle.timestamp,
  };
  return {...content, 'integrityHash': await backupIntegrityHash(content)};
}

/// The message to send for [code]: the shows readably, then the block MyTV
/// imports, as the server's `shareMessage` writes it.
String shareMessage(Map<String, Object?> code) {
  final shows = (code['shows'] as List).cast<Map<String, Object?>>();
  final block = base64Encode(utf8.encode(jsonEncode(code)));
  return [
    '${code['senderName']} recommends:',
    for (final show in shows)
      switch (_nonEmptyString(show['service'])) {
        final service? => '• ${show['title']} ($service)',
        null => '• ${show['title']}',
      },
    '',
    'In MyTV, copy this whole message and choose Import:',
    _beginMarker,
    block,
    _endMarker,
  ].join('\n');
}

/// Whether [code] carries the hash of the rest of it, which a code damaged
/// on the way does not.
Future<bool> hasIntactHash(Map<String, Object?> code) async {
  final claimed = code['integrityHash'];
  if (claimed is! String) return false;
  return claimed ==
      await backupIntegrityHash({...code}..remove('integrityHash'));
}

/// A friend invite: the profile's name and id, so the friend can add this
/// profile to their Friend Network. Matches the web's `ContactSheet` invite
/// field for field.
String buildFriendInvite({required String name, required String profileId}) {
  final invite = {
    'type': 'mytv-friend-invite',
    'name': name,
    'profileId': profileId,
  };
  final armored = base64Encode(utf8.encode(jsonEncode(invite)));
  return '$_beginMarker\n$armored\n$_endMarker';
}

String? _nonEmptyString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// A code that holds a title of no media type this version knows, which a
/// newer MyTV could send.
class UnreadableShareException implements Exception {
  const UnreadableShareException();
}

/// What a pasted MyTV bundle turned out to be, like the web's
/// `parseImportBundle` followed by its switch on `type`.
sealed class ImportedBundle {
  const ImportedBundle();
}

class FriendInviteBundle extends ImportedBundle {
  const FriendInviteBundle({required this.name, required this.profileId});

  final String name;
  final String profileId;
}

/// A share code, not yet checked: [ShareImportService.check] verifies its
/// hash before reading anything else.
class ShareCodeBundle extends ImportedBundle {
  const ShareCodeBundle(this.code);

  final Map<String, Object?> code;
}

/// An armored block that does not decode, which a chat app or a cut-off
/// paste does to a share code.
class DamagedBundle extends ImportedBundle {
  const DamagedBundle();
}

/// A backup file, which is restored elsewhere rather than imported here.
class BackupBundle extends ImportedBundle {
  const BackupBundle();
}

/// A share code of a later or earlier version than this one.
class OtherVersionBundle extends ImportedBundle {
  const OtherVersionBundle({required this.newer});

  final bool newer;
}

/// Not a MyTV bundle, or a bundle this screen has no use for.
class UnreadableBundle extends ImportedBundle {
  const UnreadableBundle();
}

/// Reads pasted text, which may wrap the bundle in the sender's message. A
/// bundle may also be bare JSON, as a recommendations file is and the web
/// accepts.
ImportedBundle readImportedBundle(String text) {
  final payload = _armoredPayload(text);
  final Object? decoded;
  try {
    decoded = jsonDecode(
      payload == null ? text.trim() : utf8.decode(base64Decode(payload)),
    );
  } on FormatException {
    return payload == null ? const UnreadableBundle() : const DamagedBundle();
  }
  if (decoded is! Map) {
    return payload == null ? const UnreadableBundle() : const DamagedBundle();
  }
  final json = decoded.cast<String, Object?>();
  final type = json['type'];
  if (type == shareCodeType) {
    return switch (json['v']) {
      shareCodeVersion => ShareCodeBundle(json),
      final int v => OtherVersionBundle(newer: v > shareCodeVersion),
      _ => const DamagedBundle(),
    };
  }
  if (type == 'mytv-friend-invite') {
    return FriendInviteBundle(
      name: _nonEmptyString(json['name']) ?? '',
      profileId: _nonEmptyString(json['profileId']) ?? '',
    );
  }
  if (type is String && type.startsWith('mytv-backup')) {
    return const BackupBundle();
  }
  return const UnreadableBundle();
}
