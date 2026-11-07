import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/contacts/contact_mutation_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/sources/source_mutation_service.dart';

import 'support/test_database.dart';

// The server applies every field an update sends, so an update carries only
// what changed: a source sends each changed group whole, with the version it
// started from, and nothing of the groups it left alone.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
  });

  Future<Map<String, Object?>> onlyQueued(String profileId) async {
    final queued = await database.getQueuedOperations(profileId: profileId);
    expect(queued, hasLength(1));
    return (jsonDecode(queued.single.payloadJson!) as Map)
        .cast<String, Object?>();
  }

  group('a source update', () {
    const source = LocalSource(
      id: 'source-1',
      profileId: 'jo',
      name: 'Hulu',
      type: 'streaming',
      isActive: true,
      updatedAt: 1000,
      detailsVersion: 2,
      availabilityVersion: 5,
      relationshipVersion: 3,
    );
    Future<void> update({String name = 'Hulu', int? suspendedAt}) {
      final service = SourceMutationService(
        database: database,
        profileIdProvider: () async => 'jo',
      );
      return service.updateSource(
        source,
        name: name,
        type: source.type,
        networkName: source.networkName,
        aliasForSourceId: source.aliasForSourceId,
        providedBySourceId: source.providedBySourceId,
        suspendedAt: suspendedAt,
        isActive: suspendedAt == null,
      );
    }

    setUp(() => database.upsertSource(source));

    test('that renames sends only the details', () async {
      await update(name: 'Hulu + Live TV');

      final payload = await onlyQueued('jo');
      expect(payload['name'], 'Hulu + Live TV');
      expect(payload['baseVersions'], {'details': 2});
      for (final untouched in [
        'isActive',
        'suspendedAt',
        'aliasForSourceId',
        'providedBySourceId',
      ]) {
        expect(payload.containsKey(untouched), isFalse, reason: untouched);
      }
    });

    test('that suspends sends only the availability', () async {
      await update(suspendedAt: 1782043200000);

      final payload = await onlyQueued('jo');
      expect(payload['isActive'], false);
      expect(payload['suspendedAt'], 1782043200000);
      expect(payload['baseVersions'], {'availability': 5});
      expect(payload.containsKey('name'), isFalse);
    });

    test('that changes nothing sends nothing', () async {
      await update();

      expect(await database.getQueuedOperations(profileId: 'jo'), isEmpty);
    });
  });

  test('a contact update sends only what changed', () async {
    const contact = LocalContact(
      id: 'contact-1',
      profileId: 'jo',
      name: 'Alex',
      friendProfileId: 'alex-profile',
      secret: 'ALEXSECR',
      updatedAt: 1000,
    );
    await database.upsertContact(contact);
    final service = ContactMutationService(
      database: database,
      profileIdProvider: () async => 'jo',
    );

    await service.updateContact(
      contact,
      name: 'Alexandra',
      friendProfileId: contact.friendProfileId,
      secret: contact.secret,
    );

    final payload = await onlyQueued('jo');
    expect(payload.keys.toSet(), {'id', 'profileId', 'name', 'updatedAt'});
    // The device's own row keeps every field.
    final stored = await database.getEntityRow(
      table: 'contacts',
      id: 'contact-1',
    );
    expect(stored?['name'], 'Alexandra');
    expect(stored?['secret'], 'ALEXSECR');
  });
}
