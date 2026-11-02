// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';

// Encrypted share codes, ported from server/services/share.ts so Flutter can
// build a code offline with the profile's share secret.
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
      tmdbId: ShowPayloadHelper.extractTmdbIdFromShow(show),
      posterUrl: ShowPayloadHelper.asStringValue(payload['posterUrl']),
    );
  }

  final String title;
  final String? service;
  final int? tmdbId;
  final String? posterUrl;

  Map<String, Object?> toJson() => {
    'title': title,
    'service': service,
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
  final key = await Sha256().hash(utf8.encode(secret));
  final algorithm = AesGcm.with256bits();
  final nonce = iv ?? algorithm.newNonce();
  final box = await algorithm.encrypt(
    utf8.encode(jsonEncode(bundle.toJson())),
    secretKey: SecretKey(key.bytes),
    nonce: nonce,
  );
  final envelope = ShareEnvelope(
    senderId: senderId,
    senderName: bundle.senderName,
    iv: base64Encode(nonce),
    data: base64Encode(box.cipherText),
    tag: base64Encode(box.mac.bytes),
  );
  final armored = base64Encode(utf8.encode(jsonEncode(envelope.toJson())));
  return '$_beginMarker\n$armored\n$_endMarker';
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
  if (decoded is! Map<String, dynamic> || decoded['v'] != 1) return null;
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
