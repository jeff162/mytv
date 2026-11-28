// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';

// Encrypted share codes, ported from server/services/share.ts so Flutter can
// build and open codes offline with the profiles' share secrets.
// - The wire format is the server's, byte for byte: a code from either client
//   opens in the other. test/fixtures/share-bundle.json holds both to the same
//   vector, so change the format there first.
// - Field order in the JSON maps matches the server's `JSON.stringify` output.
//   Decryption does not depend on it, but the shared vector does.
// - Why the secret is short and stored plainly: docs/architecture.md,
//   "Share secrets".

const String _beginMarker = '-----BEGIN MYTV BUNDLE-----';
const String _endMarker = '-----END MYTV BUNDLE-----';

// Chat apps often turn the markers' dashes into em or en dashes, so accept
// any of the three, as the server does.
final RegExp _envelopePattern = RegExp(
  r'[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}\s*([A-Za-z0-9+/=\s]+?)\s*'
  r'[-—–]{5}END MYTV BUNDLE[-—–]{5}',
);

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

  /// A show without a media type is TV, as in a code from before movies.
  /// One that is not a media type throws [UnreadableShareException], so the
  /// code is refused rather than a title imported as the wrong kind, as the
  /// server refuses it.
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

/// The readable contents of a share code, before encryption.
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

  Map<String, Object?> toJson() => {
    'senderName': senderName,
    'shows': [for (final show in shows) show.toJson()],
    'timestamp': timestamp,
  };
}

/// The outer, unencrypted layer of a share code. The sender travels in the
/// clear so the receiver can pick the friend's secret before decrypting.
class ShareEnvelope {
  const ShareEnvelope({
    required this.senderId,
    required this.senderName,
    required this.iv,
    required this.data,
    required this.tag,
  });

  final String senderId;
  final String senderName;

  /// Base64 of the 12-byte AES-GCM nonce.
  final String iv;

  /// Base64 of the ciphertext.
  final String data;

  /// Base64 of the GCM authentication tag.
  final String tag;

  Map<String, Object?> toJson() => {
    'type': 'mytv-recommendations-file',
    'v': 1,
    'senderId': senderId,
    'senderName': senderName,
    'iv': iv,
    'data': data,
    'tag': tag,
  };
}

/// A friend invite: the profile's id and share secret, so the friend can add
/// this profile to their Friend Network and open its share codes. Matches the
/// web's `ContactSheet` invite field for field; it is armored like a share
/// code but not encrypted, because the secret is what it hands over.
String buildFriendInvite({
  required String name,
  required String profileId,
  required String secret,
}) {
  final invite = {
    'type': 'mytv-friend-invite',
    'name': name,
    'profileId': profileId,
    'secret': secret,
  };
  final armored = base64Encode(utf8.encode(jsonEncode(invite)));
  return '$_beginMarker\n$armored\n$_endMarker';
}

/// Encrypts [bundle] with [secret] and returns the armored code to send.
///
/// [iv] exists for the shared test vector. Real codes take a fresh random
/// nonce, because reusing one with the same key breaks AES-GCM.
Future<String> encryptShareBundle(
  ShareBundle bundle, {
  required String secret,
  required String senderId,
  @visibleForTesting List<int>? iv,
}) async {
  final envelope = await encryptShareEnvelope(
    bundle,
    secret: secret,
    senderId: senderId,
    iv: iv,
  );
  final armored = base64Encode(utf8.encode(jsonEncode(envelope.toJson())));
  return '$_beginMarker\n$armored\n$_endMarker';
}

/// Encrypts [bundle] into the envelope a code armors. Manage Data's Export
/// as Recommendations saves the envelope itself as a file, as the web does.
Future<ShareEnvelope> encryptShareEnvelope(
  ShareBundle bundle, {
  required String secret,
  required String senderId,
  @visibleForTesting List<int>? iv,
}) async {
  final key = await Sha256().hash(utf8.encode(secret));
  final algorithm = AesGcm.with256bits();
  final nonce = iv ?? algorithm.newNonce();
  final box = await algorithm.encrypt(
    utf8.encode(jsonEncode(bundle.toJson())),
    secretKey: SecretKey(key.bytes),
    nonce: nonce,
  );
  return ShareEnvelope(
    senderId: senderId,
    senderName: bundle.senderName,
    iv: base64Encode(nonce),
    data: base64Encode(box.cipherText),
    tag: base64Encode(box.mac.bytes),
  );
}

/// Finds a share code in pasted text, which may be surrounded by the
/// sender's message. Returns null when there is no well-formed code.
ShareEnvelope? parseShareEnvelope(String text) {
  final match = _envelopePattern.firstMatch(text);
  if (match == null) return null;
  final Object? decoded;
  try {
    final base64Text = match.group(1)!.replaceAll(RegExp(r'\s+'), '');
    decoded = jsonDecode(utf8.decode(base64Decode(base64Text)));
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;
  return _envelopeFromJson(decoded);
}

ShareEnvelope? _envelopeFromJson(Map<String, Object?> decoded) {
  if (decoded['v'] != 1) return null;
  final senderId = _nonEmptyString(decoded['senderId']);
  final iv = _nonEmptyString(decoded['iv']);
  final data = _nonEmptyString(decoded['data']);
  final tag = _nonEmptyString(decoded['tag']);
  if (senderId == null || iv == null || data == null || tag == null) {
    return null;
  }
  return ShareEnvelope(
    senderId: senderId,
    senderName: _nonEmptyString(decoded['senderName']) ?? '',
    iv: iv,
    data: data,
    tag: tag,
  );
}

String? _nonEmptyString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// Thrown when none of the given secrets opens a share code.
class ShareDecryptException implements Exception {
  const ShareDecryptException();
}

/// A code that opened but holds a title of no media type this version
/// knows, which a newer MyTV could send.
class UnreadableShareException implements Exception {
  const UnreadableShareException();
}

/// Opens a share code with the first of [secrets] that works, like the
/// server's `decryptBundle`, which tries every friend's secret. Secrets are
/// also tried trimmed, as the server does.
Future<ShareBundle> decryptShareBundle(
  ShareEnvelope envelope, {
  required Iterable<String> secrets,
}) async {
  final algorithm = AesGcm.with256bits();
  final box = SecretBox(
    base64Decode(envelope.data),
    nonce: base64Decode(envelope.iv),
    mac: Mac(base64Decode(envelope.tag)),
  );
  final candidates = {
    for (final secret in secrets) ...[secret, secret.trim()],
  }.where((secret) => secret.isNotEmpty);
  for (final secret in candidates) {
    final key = await Sha256().hash(utf8.encode(secret));
    try {
      final plain = await algorithm.decrypt(
        box,
        secretKey: SecretKey(key.bytes),
      );
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is Map) {
        return ShareBundle.fromJson(decoded.cast<String, Object?>());
      }
    } on SecretBoxAuthenticationError {
      continue;
    } on FormatException {
      continue;
    }
  }
  throw const ShareDecryptException();
}

/// What a pasted MyTV bundle turned out to be, like the web's
/// `parseImportBundle` followed by its switch on `type`.
sealed class ImportedBundle {
  const ImportedBundle();
}

class FriendInviteBundle extends ImportedBundle {
  const FriendInviteBundle({
    required this.name,
    required this.profileId,
    required this.secret,
  });

  final String name;
  final String profileId;
  final String secret;
}

class ShareCodeBundle extends ImportedBundle {
  const ShareCodeBundle(this.envelope);

  final ShareEnvelope envelope;
}

/// A backup file, which is restored elsewhere rather than imported here.
class BackupBundle extends ImportedBundle {
  const BackupBundle();
}

/// Not a MyTV bundle, or a bundle this screen has no use for.
class UnreadableBundle extends ImportedBundle {
  const UnreadableBundle();
}

/// Reads pasted text, which may wrap the bundle in the sender's message. A
/// bundle may also be bare JSON, as the web accepts.
ImportedBundle readImportedBundle(String text) {
  final shareCode = parseShareEnvelope(text);
  if (shareCode != null) return ShareCodeBundle(shareCode);

  final Object? decoded;
  try {
    final match = _envelopePattern.firstMatch(text);
    final json = match == null
        ? text.trim()
        : utf8.decode(
            base64Decode(match.group(1)!.replaceAll(RegExp(r'\s+'), '')),
          );
    decoded = jsonDecode(json);
  } on FormatException {
    return const UnreadableBundle();
  }
  if (decoded is! Map) return const UnreadableBundle();
  final bareCode = _envelopeFromJson(decoded.cast<String, Object?>());
  if (bareCode != null) return ShareCodeBundle(bareCode);
  final type = decoded['type'];
  if (type == 'mytv-friend-invite') {
    return FriendInviteBundle(
      name: _nonEmptyString(decoded['name']) ?? '',
      profileId: _nonEmptyString(decoded['profileId']) ?? '',
      secret: _nonEmptyString(decoded['secret']) ?? '',
    );
  }
  if (type is String && type.startsWith('mytv-backup')) {
    return const BackupBundle();
  }
  return const UnreadableBundle();
}
