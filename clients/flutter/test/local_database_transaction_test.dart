import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

import 'support/test_database.dart';

// LocalDatabase.transaction is what keeps a change and the queued operation
// that sends it together: nothing it wrote survives a failure, and the
// methods called inside it, including those that open a transaction of
// their own, join it rather than waiting on it.
void main() {
  const profileId = 'profile-a';
  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
  });

  LocalShow show(String id) => LocalShow(
    id: id,
    profileId: profileId,
    title: 'Show $id',
    status: 'watching',
    updatedAt: 1,
  );

  LocalSyncQueueItem create(String id) => LocalSyncQueueItem(
    operationId: 'op-$id',
    profileId: profileId,
    entityType: 'show',
    entityId: id,
    action: 'create',
    payloadJson: '{}',
    createdAt: 1,
  );

  LocalRecommender recommender(String parentId) => LocalRecommender(
    id: 'rec-$parentId',
    profileId: profileId,
    parentKind: 'show',
    parentId: parentId,
    name: 'Pat',
    createdAt: 1,
  );

  Future<int> queued() => database.countQueuedOperations(profileId: profileId);

  test('a failure leaves neither the row nor its queued operation', () async {
    await expectLater(
      database.transaction(() async {
        await database.upsertShow(show('s1'));
        await database.enqueueOperation(create('s1'));
        await database.insertRecommender(recommender('s1'));
        throw StateError('killed');
      }),
      throwsStateError,
    );

    expect(await database.getShow(profileId: profileId, id: 's1'), isNull);
    expect(await queued(), 0);
    expect(await database.getRecommenders(profileId: profileId), isEmpty);
  });

  test('nested transactions join the outer one and commit with it', () async {
    await database.transaction(() async {
      await database.upsertShow(show('s1'));
      await database.transaction(() async {
        await database.storeLocalEdit(
          show: show('s2'),
          operations: [create('s2')],
        );
        await database.insertRecommender(recommender('s2'));
      });
      await database.enqueueOperation(create('s1'));
    });

    expect(await database.getShow(profileId: profileId, id: 's1'), isNotNull);
    expect(await database.getShow(profileId: profileId, id: 's2'), isNotNull);
    expect(await queued(), 2);
    expect(await database.getRecommenders(profileId: profileId), hasLength(1));
  });

  test('a failure after a nested transaction rolls that back too', () async {
    await expectLater(
      database.transaction(() async {
        await database.transaction(
          () => database.storeLocalEdit(
            show: show('s1'),
            operations: [create('s1')],
          ),
        );
        throw StateError('killed');
      }),
      throwsStateError,
    );

    expect(await database.getShow(profileId: profileId, id: 's1'), isNull);
    expect(await queued(), 0);
  });

  test('work outside a transaction waits for it rather than joining', () async {
    late Future<LocalShow?> outside;
    await database.transaction(() async {
      await database.upsertShow(show('s1'));
      // Started outside the transaction's zone, as another caller would.
      outside = Zone.root.run(
        () => database.getShow(profileId: profileId, id: 's1'),
      );
    });

    expect(await outside, isNotNull);
  });
}
