import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommender_conversion.dart';
import 'package:mytv_flutter/src/recommendations/recommender_rows.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  test('ids follow the shared fixture', () {
    final fixture = _loadFixture('recommender-ids.json');
    for (final c in (fixture['cases'] as List).cast<Map>()) {
      expect(
        recommenderId(
          parentKind: c['parentKind'] as String,
          parentId: c['parentId'] as String,
          contactId: c['contactId'] as String?,
          name: c['name'] as String,
        ),
        c['id'],
      );
    }
  });

  test('the text conversion follows the shared fixture', () {
    final fixture = _loadFixture('recommender-conversion.json');
    for (final c in (fixture['split'] as List).cast<Map>()) {
      expect(splitRecommenderNames(c['text'] as String?), c['names']);
    }
    for (final c in (fixture['notes'] as List).cast<Map>()) {
      final converted = convertAcceptNotes(c['comments'] as String?);
      expect(converted.names, c['names'], reason: '${c['comments']}');
      expect(converted.comments, c['result'], reason: '${c['comments']}');
    }
    for (final c in (fixture['match'] as List).cast<Map>()) {
      final friends = (c['friends'] as List).cast<String>();
      final match = matchFriendByName(
        c['name'] as String,
        friends.indexed,
        (friend) => friend.$2,
      );
      expect(match?.$1, c['match'], reason: c['name'] as String);
    }
  });

  // Each test uses its own profile and ids.
  Future<({String profileId, String showId, String recId, String sidId})>
  seed() async {
    final suffix = DateTime.now().microsecondsSinceEpoch.toString();
    final profileId = 'profile-$suffix';
    final ids = (
      profileId: profileId,
      showId: 'show-$suffix',
      recId: 'rec-$suffix',
      sidId: 'sid-$suffix',
    );
    await database.upsertShow(
      LocalShow(
        id: ids.showId,
        profileId: profileId,
        title: 'Andor',
        status: 'watching',
        updatedAt: 1000,
      ),
    );
    await database.upsertRecommendation(
      LocalRecommendation(
        id: ids.recId,
        profileId: profileId,
        title: 'Shogun',
        updatedAt: 1000,
      ),
    );
    await database.upsertContact(
      LocalContact(
        id: ids.sidId,
        profileId: profileId,
        name: 'Sid',
        updatedAt: 1000,
      ),
    );
    return ids;
  }

  test('a row is added once, queued once, and named by the friend', () async {
    final ids = await seed();
    final rows = RecommenderRows(database: database);

    final added = await rows.add(
      profileId: ids.profileId,
      parentKind: 'show',
      parentId: ids.showId,
      contactId: ids.sidId,
      name: 'Sidney',
    );
    expect(added?.name, 'Sid');
    expect(added?.id, 'show:${ids.showId}:contact:${ids.sidId}');
    // A second device's add of the same person is the same row.
    expect(
      await rows.add(
        profileId: ids.profileId,
        parentKind: 'show',
        parentId: ids.showId,
        contactId: ids.sidId,
        name: 'Sid',
      ),
      isNull,
    );
    // Someone else's friend is not linked.
    final pat = await rows.add(
      profileId: ids.profileId,
      parentKind: 'show',
      parentId: ids.showId,
      contactId: 'another-profiles-contact',
      name: 'Pat',
    );
    expect(pat?.contactId, isNull);
    expect(pat?.id, 'show:${ids.showId}:name:pat');

    final queued = await database.getQueuedOperations(
      profileId: ids.profileId,
      entityTypes: {'recommender'},
    );
    expect(queued.map((op) => op.entityId), [added!.id, pat!.id]);
    expect(jsonDecode(queued.first.payloadJson!), added.toRow());
  });

  test('rows follow their parent\'s delete and their friend\'s rename and '
      'delete', () async {
    final ids = await seed();
    final rows = RecommenderRows(database: database);
    for (final parent in [
      ('show', ids.showId),
      ('recommendation', ids.recId),
    ]) {
      await rows.add(
        profileId: ids.profileId,
        parentKind: parent.$1,
        parentId: parent.$2,
        contactId: ids.sidId,
        name: 'Sid',
      );
    }
    Future<List<(String, String?, String)>> stored() async => [
      for (final row in await database.getRecommenders(
        profileId: ids.profileId,
      ))
        (row.parentKind, row.contactId, row.name),
    ];

    await database.upsertContact(
      LocalContact(
        id: ids.sidId,
        profileId: ids.profileId,
        name: 'Sid B',
        updatedAt: 2000,
      ),
    );
    // Storing the friend again replaces the row, which renames the rows
    // and does not count as a delete.
    expect(await stored(), [
      ('show', ids.sidId, 'Sid B'),
      ('recommendation', ids.sidId, 'Sid B'),
    ]);
    await database.deleteEntity(table: 'contacts', id: ids.sidId);
    expect(await stored(), [
      ('show', null, 'Sid B'),
      ('recommendation', null, 'Sid B'),
    ]);

    await database.deleteEntity(table: 'shows', id: ids.showId);
    await database.deleteEntity(table: 'recommendations', id: ids.recId);
    expect(await stored(), isEmpty);
  });

  test('setFor saves a whole list: removed rows go, kept rows stay', () async {
    final ids = await seed();
    final rows = RecommenderRows(database: database);
    Future<List<String>> stored() async => [
      for (final row in await database.getRecommenders(
        profileId: ids.profileId,
      ))
        row.id,
    ];
    await rows.setFor(
      profileId: ids.profileId,
      parentKind: 'show',
      parentId: ids.showId,
      entries: [
        (contactId: ids.sidId, name: 'Sid'),
        (contactId: null, name: 'Uncle Bob'),
      ],
    );
    await rows.setFor(
      profileId: ids.profileId,
      parentKind: 'show',
      parentId: ids.showId,
      entries: [(contactId: null, name: 'uncle bob')],
    );
    expect(await stored(), ['show:${ids.showId}:name:uncle bob']);
    final queued = await database.getQueuedOperations(
      profileId: ids.profileId,
      entityTypes: {'recommender'},
    );
    expect(queued.map((op) => (op.action, op.entityId)), [
      ('create', 'show:${ids.showId}:contact:${ids.sidId}'),
      ('create', 'show:${ids.showId}:name:uncle bob'),
      ('delete', 'show:${ids.showId}:contact:${ids.sidId}'),
    ]);
  });

  test(
    'relink links text rows to a friend and keeps linked ones as text',
    () async {
      final ids = await seed();
      final rows = RecommenderRows(database: database);
      final text = await rows.add(
        profileId: ids.profileId,
        parentKind: 'show',
        parentId: ids.showId,
        contactId: null,
        name: 'sid',
      );
      await rows.relink([text!], ids.sidId);
      var stored = await database.getRecommenders(profileId: ids.profileId);
      expect(stored.map((row) => (row.id, row.contactId, row.name)), [
        ('show:${ids.showId}:contact:${ids.sidId}', ids.sidId, 'Sid'),
      ]);

      await rows.relink(stored, null);
      stored = await database.getRecommenders(profileId: ids.profileId);
      expect(stored.map((row) => (row.id, row.contactId, row.name)), [
        ('show:${ids.showId}:name:sid', null, 'Sid'),
      ]);
      // Each change is a remove and an add, the add after the remove.
      final queued = await database.getQueuedOperations(
        profileId: ids.profileId,
        entityTypes: {'recommender'},
      );
      expect(queued.map((op) => op.action), [
        'create',
        'delete',
        'create',
        'delete',
        'create',
      ]);
      expect(queued[2].createdAt, greaterThan(queued[1].createdAt));
    },
  );

  test('copy gives a new parent the old one\'s rows', () async {
    final ids = await seed();
    final rows = RecommenderRows(database: database);
    await rows.add(
      profileId: ids.profileId,
      parentKind: 'recommendation',
      parentId: ids.recId,
      contactId: ids.sidId,
      name: 'Sid',
    );
    await rows.add(
      profileId: ids.profileId,
      parentKind: 'recommendation',
      parentId: ids.recId,
      contactId: null,
      name: 'Uncle Bob',
    );

    await rows.copy(
      profileId: ids.profileId,
      fromKind: 'recommendation',
      fromId: ids.recId,
      toKind: 'show',
      toId: ids.showId,
    );

    final copied = await database.getRecommenders(
      profileId: ids.profileId,
      parentKind: 'show',
      parentId: ids.showId,
    );
    expect(copied.map((row) => row.id).toSet(), {
      'show:${ids.showId}:contact:${ids.sidId}',
      'show:${ids.showId}:name:uncle bob',
    });
  });
}

Map<String, dynamic> _loadFixture(String name) {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/$name');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/$name');
    }
    directory = parent;
  }
}
