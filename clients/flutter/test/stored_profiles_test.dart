import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';

import 'support/test_database.dart';

// The profile lists this device stores are read entry by entry, and saving
// one moves what couldn't be read aside rather than writing over it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
  });

  const key = 'session.localProfilesJson';

  Map<String, Object?> profile(String id) => {
    'id': id,
    'name': 'Profile $id',
    'originKind': 'device',
    'private': true,
  };

  Future<List<Object?>> stored(String key) async =>
      jsonDecode((await database.getSetting(key))!) as List<Object?>;

  test(
    'an entry that can\'t be read leaves the rest, and is kept aside when the list is saved',
    () async {
      final broken = {'id': 5, 'name': 'Broken'};
      await database.setSetting(
        key: key,
        value: jsonEncode([profile('one'), broken, profile('two')]),
      );

      expect(
        await SessionBootstrapService.storedProfile(database, 'two'),
        isNotNull,
      );
      await SessionBootstrapService.setProfilePrivate(
        database,
        'one',
        private: false,
      );

      final saved = await stored(key);
      expect([for (final entry in saved) (entry as Map)['id']], ['one', 'two']);
      expect((saved.first as Map)['private'], false);
      expect(await stored('$key.unreadable'), [jsonEncode(broken)]);
    },
  );

  test('an entry kept aside and read again is kept once', () async {
    final broken = {'id': 5, 'name': 'Broken'};
    final list = jsonEncode([profile('one'), broken]);
    // The list not saved after the entry was kept: the app stopped between
    // the two writes.
    for (var i = 0; i < 2; i++) {
      await database.setSetting(key: key, value: list);
      await SessionBootstrapService.setProfilePrivate(
        database,
        'one',
        private: false,
      );
    }

    expect(await stored('$key.unreadable'), [jsonEncode(broken)]);
  });

  test(
    'a list that can\'t be read at all is kept aside, not replaced',
    () async {
      await database.setSetting(key: key, value: 'not a list');

      await SessionBootstrapService(database: database).offlineSession();

      expect(await stored(key), isEmpty);
      expect(await stored('$key.unreadable'), ['not a list']);
    },
  );
}
