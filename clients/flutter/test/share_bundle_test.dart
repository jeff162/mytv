import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

// The same vector is checked by server/tests/shareBundle.test.ts, so a code
// built by either client opens in the other.
void main() {
  final vector = _loadVector();
  final bundleJson = vector['bundle'] as Map<String, dynamic>;
  final bundle = ShareBundle(
    senderName: bundleJson['senderName'] as String,
    timestamp: bundleJson['timestamp'] as int,
    shows: [
      for (final show in (bundleJson['shows'] as List<dynamic>))
        ShareBundleShow(
          title: show['title'] as String,
          mediaType: readMediaType(show['mediaType'])!,
          service: show['service'] as String?,
          tmdbId: show['tmdbId'] as int?,
          posterUrl: show['posterUrl'] as String?,
        ),
    ],
  );
  final armored = vector['armored'] as String;

  test('bundle serializes to the server plaintext', () {
    expect(jsonEncode(bundle.toJson()), vector['plaintext']);
  });

  test('encrypting with the vector IV produces the server code', () async {
    final code = await encryptShareBundle(
      bundle,
      secret: vector['secret'] as String,
      senderId: vector['senderId'] as String,
      iv: base64Decode(vector['iv'] as String),
    );
    expect(code, armored);
  });

  test('encrypting without an IV uses a fresh nonce each time', () async {
    Future<ShareEnvelope> encrypt() async => parseShareEnvelope(
      await encryptShareBundle(
        bundle,
        secret: vector['secret'] as String,
        senderId: vector['senderId'] as String,
      ),
    )!;
    final first = await encrypt();
    final second = await encrypt();
    expect(base64Decode(first.iv), hasLength(12));
    expect(first.iv, isNot(second.iv));
  });

  test('parses the server code', () {
    final envelope = parseShareEnvelope(armored)!;
    expect(envelope.senderId, vector['senderId']);
    expect(envelope.senderName, bundleJson['senderName']);
    expect(envelope.toJson(), _innerEnvelope(armored));
  });

  test('parses a code pasted from a chat app', () {
    final body = armored.split('\n')[1];
    final wrapped = [
      for (var i = 0; i < body.length; i += 76)
        body.substring(i, i + 76 > body.length ? body.length : i + 76),
    ].join('\r\n');
    final pasted =
        'Hey! Here are some TV recommendations for you in MyTV:\n\n'
        '—————BEGIN MYTV BUNDLE–––––\n$wrapped\n-----END MYTV BUNDLE—————\n\n'
        "(Copy this code and click 'Import' in your MyTV app)";

    expect(parseShareEnvelope(pasted)?.toJson(), _innerEnvelope(armored));
  });

  test('rejects text without a well-formed code', () {
    String armor(Object envelope) =>
        '-----BEGIN MYTV BUNDLE-----\n'
        '${base64Encode(utf8.encode(jsonEncode(envelope)))}\n'
        '-----END MYTV BUNDLE-----';
    final valid = _innerEnvelope(armored);

    expect(parseShareEnvelope('no code here'), isNull);
    expect(
      parseShareEnvelope(
        '-----BEGIN MYTV BUNDLE-----\nAAAA\n-----END MYTV BUNDLE-----',
      ),
      isNull,
    );
    expect(parseShareEnvelope(armor({...valid, 'v': 2})), isNull);
    expect(parseShareEnvelope(armor({...valid, 'tag': ''})), isNull);
    expect(parseShareEnvelope(armor([valid])), isNull);
  });

  test(
    'the server code decrypts to its bundle with the right secret',
    () async {
      final envelope = parseShareEnvelope(armored)!;
      final opened = await decryptShareBundle(
        envelope,
        secrets: ['WRONGKEY', ' ${vector['secret']} '],
      );
      expect(jsonEncode(opened.toJson()), vector['plaintext']);
      expect(
        () => decryptShareBundle(envelope, secrets: ['WRONGKEY']),
        throwsA(isA<ShareDecryptException>()),
      );
    },
  );

  test('pasted text is read as a share code, invite or backup', () {
    String armorJson(Object value) =>
        '-----BEGIN MYTV BUNDLE-----\n'
        '${base64Encode(utf8.encode(jsonEncode(value)))}\n'
        '-----END MYTV BUNDLE-----';

    expect(
      readImportedBundle('Watch these!\n$armored'),
      isA<ShareCodeBundle>(),
    );
    // A bare JSON code, as the web accepts.
    expect(
      readImportedBundle(jsonEncode(_innerEnvelope(armored))),
      isA<ShareCodeBundle>(),
    );

    final invite = readImportedBundle(
      buildFriendInvite(name: 'Alice', profileId: 'alice', secret: 'KEY12345'),
    );
    expect(invite, isA<FriendInviteBundle>());
    expect((invite as FriendInviteBundle).profileId, 'alice');
    expect(invite.secret, 'KEY12345');

    expect(
      readImportedBundle(armorJson({'type': 'mytv-backup-all'})),
      isA<BackupBundle>(),
    );
    expect(readImportedBundle('hello'), isA<UnreadableBundle>());
    expect(
      readImportedBundle(armorJson({'type': 'something-else'})),
      isA<UnreadableBundle>(),
    );
  });
}

Map<String, dynamic> _innerEnvelope(String armored) =>
    jsonDecode(utf8.decode(base64Decode(armored.split('\n')[1])))
        as Map<String, dynamic>;

Map<String, dynamic> _loadVector() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/share-bundle.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/share-bundle.json');
    }
    directory = parent;
  }
}
