import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

// The same fixture is checked by server/tests/shareBundle.test.ts, so a code
// built by either client reads in the other.
void main() {
  final fixture = _loadFixture();
  final bundleJson = fixture['bundle'] as Map<String, dynamic>;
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
  final code = fixture['code'] as Map<String, dynamic>;
  final message = fixture['message'] as String;

  String armor(Object json) =>
      '-----BEGIN MYTV BUNDLE-----\n'
      '${base64Encode(utf8.encode(jsonEncode(json)))}\n'
      '-----END MYTV BUNDLE-----';

  test('a code builds to the server code and message', () async {
    final built = await buildShareCode(
      senderId: fixture['senderId'] as String,
      bundle: bundle,
    );
    expect(jsonEncode(built), jsonEncode(code));
    expect(shareMessage(built), message);
  });

  test('the server message reads back to its code, intact', () async {
    final read = readImportedBundle(message);
    expect(read, isA<ShareCodeBundle>());
    final readCode = (read as ShareCodeBundle).code;
    expect(readCode, code);
    expect(await hasIntactHash(readCode), isTrue);
    // A recommendations file holds the code's JSON bare.
    expect(
      (readImportedBundle(jsonEncode(code)) as ShareCodeBundle).code,
      code,
    );
  });

  test('a message rewrapped by a chat app still reads', () {
    final lines = message.split('\n');
    final body = lines[lines.length - 2];
    final wrapped = [
      for (var i = 0; i < body.length; i += 76)
        body.substring(i, i + 76 > body.length ? body.length : i + 76),
    ].join('\r\n');
    final pasted = [
      ...lines.sublist(0, lines.length - 3),
      '—————BEGIN MYTV BUNDLE–––––',
      wrapped,
      '-----END MYTV BUNDLE—————',
    ].join('\n').replaceAll("'", '’');

    expect((readImportedBundle(pasted) as ShareCodeBundle).code, code);
  });

  test('a code changed on the way fails its hash', () async {
    expect(await hasIntactHash({...code, 'senderName': 'Mallory'}), isFalse);
    expect(await hasIntactHash({...code}..remove('integrityHash')), isFalse);
    expect(
      readImportedBundle(
        '-----BEGIN MYTV BUNDLE-----\nAAAA\n-----END MYTV BUNDLE-----',
      ),
      isA<DamagedBundle>(),
    );
  });

  // A block found with one pattern backtracked on a run of spaces with no
  // END marker, taking time that grew with the square of its length.
  test('a long run of spaces with no end marker is read at once', () {
    final pasted = '-----BEGIN MYTV BUNDLE-----A${' ' * 200000}';
    final stopwatch = Stopwatch()..start();
    expect(readImportedBundle(pasted), isA<UnreadableBundle>());
    expect(stopwatch.elapsedMilliseconds, lessThan(1000));
  });

  test(
    'a block with something other than base64 between its markers is damaged',
    () {
      expect(
        readImportedBundle(
          '-----BEGIN MYTV BUNDLE-----\nnot a code!\n-----END MYTV BUNDLE-----',
        ),
        isA<DamagedBundle>(),
      );
    },
  );

  test('pasted text is read as a share code, invite or backup', () {
    expect(
      readImportedBundle('Watch these!\n$message'),
      isA<ShareCodeBundle>(),
    );
    // A share code of another version says which way it differs.
    expect(
      (readImportedBundle(armor({...code, 'v': 1})) as OtherVersionBundle)
          .newer,
      isFalse,
    );
    expect(
      (readImportedBundle(armor({...code, 'v': 3})) as OtherVersionBundle)
          .newer,
      isTrue,
    );

    final invite = readImportedBundle(
      buildFriendInvite(name: 'Alice', profileId: 'alice'),
    );
    expect(invite, isA<FriendInviteBundle>());
    expect((invite as FriendInviteBundle).profileId, 'alice');
    expect(invite.name, 'Alice');

    expect(
      readImportedBundle(armor({'type': 'mytv-backup-all'})),
      isA<BackupBundle>(),
    );
    expect(readImportedBundle('hello'), isA<UnreadableBundle>());
    expect(
      readImportedBundle(armor({'type': 'something-else'})),
      isA<UnreadableBundle>(),
    );
  });
}

Map<String, dynamic> _loadFixture() {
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
