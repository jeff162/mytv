import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/home/home_snapshot_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/security/secure_settings_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/sync/local_sync_service.dart';
import 'package:mytv_flutter/src/sync/sync_client.dart';
import 'package:mytv_flutter/src/sync/sync_types.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalSyncService conflict handling', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = await initializeTestDatabase();
    });

    test(
      'older pulled show update does not overwrite newer local row',
      () async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const localUpdatedAt = 1782043200000;
        const remoteUpdatedAt = 1782036000000;

        await database.upsertShow(
          const LocalShow(
            id: 'placeholder',
            profileId: 'placeholder',
            title: 'placeholder',
            status: 'watching',
            updatedAt: localUpdatedAt,
          ),
        );
        await database.deleteEntity(table: 'shows', id: 'placeholder');

        await database.upsertShow(
          LocalShow(
            id: showId,
            profileId: profileId,
            title: 'Local title',
            status: 'watching',
            updatedAt: localUpdatedAt,
            rawJson: jsonEncode({
              'id': showId,
              'title': 'Local title',
              'updatedAt': localUpdatedAt,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _buildSyncClient(
            profileId: profileId,
            responseBody: {
              'success': true,
              'cursor': 1,
              'latestSequence': 1,
              'hasMore': false,
              'operations': [
                {
                  'operationId': 'op-$suffix',
                  'deviceId': 'remote-device',
                  'profileId': profileId,
                  'entityType': 'show',
                  'entityId': showId,
                  'action': 'update',
                  'createdAt': remoteUpdatedAt,
                  'receivedAt': remoteUpdatedAt,
                  'sequence': 1,
                  'payload': {
                    'id': showId,
                    'profileId': profileId,
                    'title': 'Older remote title',
                    'status': 'watching',
                    'updatedAt': remoteUpdatedAt,
                  },
                },
              ],
            },
          ),
        );

        await service.pullAndApply();

        final row = await database.getEntityRow(table: 'shows', id: showId);
        expect(row, isNotNull);
        expect(row!['title'], 'Local title');
        expect(row['updatedAt'], localUpdatedAt);
      },
    );

    test('older pulled delete does not remove newer local row', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-delete';
      final profileId = 'profile-$suffix';
      final showId = 'show-$suffix';
      const localUpdatedAt = 1782043200000;
      const remoteDeletedAt = 1782036000000;

      await database.upsertShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Still here',
          status: 'watching',
          updatedAt: localUpdatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'title': 'Still here',
            'updatedAt': localUpdatedAt,
          }),
        ),
      );

      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _buildSyncClient(
          profileId: profileId,
          responseBody: {
            'success': true,
            'cursor': 1,
            'latestSequence': 1,
            'hasMore': false,
            'operations': [
              {
                'operationId': 'delete-$suffix',
                'deviceId': 'remote-device',
                'profileId': profileId,
                'entityType': 'show',
                'entityId': showId,
                'action': 'delete',
                'createdAt': remoteDeletedAt,
                'receivedAt': remoteDeletedAt,
                'sequence': 1,
                'payload': {'id': showId, 'profileId': profileId},
              },
            ],
          },
        ),
      );

      await service.pullAndApply();

      final row = await database.getEntityRow(table: 'shows', id: showId);
      expect(row, isNotNull);
      expect(row!['title'], 'Still here');
      expect(row['updatedAt'], localUpdatedAt);
    });

    // Another device unlinked the friend and cleared the notes and service.
    // The server sends the whole row, so null means cleared, not unknown.
    test('a field the server sends as null is cleared here', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-cleared';
      final profileId = 'profile-$suffix';
      final contactId = 'contact-$suffix';
      final recommendationId = 'rec-$suffix';
      const localUpdatedAt = 1782036000000;
      const remoteUpdatedAt = 1782043200000;

      await database.upsertContact(
        LocalContact(
          id: contactId,
          profileId: profileId,
          name: 'Pat',
          friendProfileId: 'friend-profile',
          updatedAt: localUpdatedAt,
        ),
      );
      await database.upsertRecommendation(
        LocalRecommendation(
          id: recommendationId,
          profileId: profileId,
          title: 'Slow Horses',
          notes: 'From Sid',
          service: 'Apple TV+',
          updatedAt: localUpdatedAt,
        ),
      );

      Map<String, Object?> update(
        int sequence,
        String entityType,
        String entityId,
        Map<String, Object?> payload,
      ) => {
        'operationId': 'update-$entityId',
        'deviceId': 'remote-device',
        'profileId': profileId,
        'entityType': entityType,
        'entityId': entityId,
        'action': 'update',
        'createdAt': remoteUpdatedAt,
        'receivedAt': remoteUpdatedAt,
        'sequence': sequence,
        'payload': {
          'id': entityId,
          'profileId': profileId,
          'updatedAt': remoteUpdatedAt,
          ...payload,
        },
      };
      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _buildSyncClient(
          profileId: profileId,
          responseBody: {
            'success': true,
            'cursor': 2,
            'latestSequence': 2,
            'hasMore': false,
            'operations': [
              update(1, 'contact', contactId, {
                'name': 'Pat',
                'friendProfileId': null,
              }),
              update(2, 'recommendation', recommendationId, {
                'title': 'Slow Horses',
                'mediaType': 'tv',
                'notes': null,
                'service': null,
              }),
            ],
          },
        ),
      );

      await service.pullAndApply();

      final contact = (await database.getContacts(profileId: profileId)).single;
      expect(contact.friendProfileId, isNull);
      final recommendation = (await database.getRecommendations(
        profileId: profileId,
      )).single;
      expect(recommendation.notes, isNull);
      expect(recommendation.service, isNull);
    });

    test(
      'pull result reports when server requires snapshot recovery',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-stale-cursor';
        final profileId = 'profile-$suffix';

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _buildSyncClient(
            profileId: profileId,
            responseBody: {
              'success': true,
              'cursor': 12,
              'latestSequence': 12,
              'hasMore': false,
              'snapshotRequired': true,
              'operations': [],
            },
          ),
        );

        final result = await service.pullAndApply(since: 1);

        expect(result.cursor, 12);
        expect(result.latestSequence, 12);
        expect(result.appliedCount, 0);
        expect(result.snapshotRequired, isTrue);
      },
    );

    test(
      'a push older than the server purge point keeps its changes for the user to decide',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-gap-push';
        final profileId = 'profile-$suffix';
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-gap-$suffix',
            profileId: profileId,
            entityType: 'show',
            entityId: 'show-$suffix',
            action: 'update',
            payloadJson: jsonEncode({
              'id': 'show-$suffix',
              'profileId': profileId,
              'title': 'Stale local edit',
              'updatedAt': 1782046800000,
            }),
            createdAt: 1782046800000,
          ),
        );

        Object? pushedCursor;
        final service = LocalSyncService(
          database: database,
          cursor: 7,
          profileId: profileId,
          syncClient: SyncClient.forTesting(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: _withSnapshot((http.Request request) async {
              if (request.url.path == '/api/sync/push') {
                pushedCursor = (jsonDecode(request.body) as Map)['cursor'];
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'accepted': 0,
                    'applied': 0,
                    'storedOnly': 0,
                    'skipped': 1,
                    'cursor': 12,
                    'snapshotRequired': true,
                    'errors': [
                      {
                        'operationId': 'queued-gap-$suffix',
                        'error': 'snapshot required',
                      },
                    ],
                  }),
                  200,
                );
              }
              return http.Response(jsonEncode({'success': true}), 200);
            }),
          ),
        );

        await expectLater(
          service.pushQueuedOperations(),
          throwsA(
            isA<SyncResetPending>().having(
              (reset) => reset.kind,
              'kind',
              SyncResetKind.deviceAway,
            ),
          ),
        );

        expect(pushedCursor, 7);
        final counts = await database.getCounts(profileId: profileId);
        expect(counts.queuedOperations, 1);
        expect(
          await database.getSetting(
            'sync.lastRejectedOperations.$profileId.kind',
          ),
          isNull,
        );
      },
    );

    test('server rejected push discards queued operation with report', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-rejected-push';
      final profileId = 'profile-$suffix';
      final operationId = 'queued-rejected-$suffix';
      final showId = 'show-$suffix';
      await database.upsertShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Rejected local edit',
          status: 'watching',
          service: 'Hulu',
          updatedAt: 1782046800000,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Rejected local edit',
            'status': 'watching',
            'service': 'Hulu',
            'currentSeason': 5,
            'currentEpisode': 4,
            'updatedAt': 1782046800000,
            'progressVersion': 3,
          }),
        ),
      );
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: operationId,
          profileId: profileId,
          entityType: 'show',
          entityId: showId,
          action: 'update',
          payloadJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Rejected local edit',
            'currentSeason': 5,
            'currentEpisode': 4,
            'updatedAt': 1782046800000,
          }),
          createdAt: 1782046800000,
        ),
      );

      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: SyncClient.forTesting(
          baseUrl: 'http://localhost:3000',
          deviceId: 'test-device',
          authTokenProvider: () async => null,
          accountIdProvider: () async => 'local',
          profileIdProvider: () async => profileId,
          httpClient: _withSnapshot((http.Request request) async {
            if (request.url.path == '/api/sync/push') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'accepted': 1,
                  'applied': 0,
                  'storedOnly': 0,
                  'skipped': 1,
                  'cursor': 12,
                  'errors': [
                    {
                      'operationId': operationId,
                      'error': 'stale show progress version',
                    },
                  ],
                }),
                200,
              );
            }
            if (request.url.path == '/api/sync/pull') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'cursor': 12,
                  'latestSequence': 12,
                  'hasMore': false,
                  'operations': [],
                }),
                200,
              );
            }
            if (request.url.path == '/api/shows') {
              return http.Response(
                jsonEncode([
                  {
                    'id': showId,
                    'profileId': profileId,
                    'title': 'Rejected local edit',
                    'status': 'watching',
                    'service': 'Hulu',
                    'currentSeason': 5,
                    'currentEpisode': 5,
                    'updatedAt': 1782050400000,
                    'progressVersion': 4,
                  },
                ]),
                200,
              );
            }
            if (request.url.path == '/api/sources' ||
                request.url.path == '/api/recommendations' ||
                request.url.path == '/api/contacts' ||
                request.url.path == '/api/share/received') {
              return http.Response(jsonEncode([]), 200);
            }
            return http.Response(jsonEncode({'success': true}), 200);
          }),
        ),
      );

      final pushed = (await service.pushQueuedOperations()).applied;

      final counts = await database.getCounts(profileId: profileId);
      expect(pushed, 0);
      expect(counts.queuedOperations, 0);
      expect(
        await database.getSetting(
          'sync.lastRejectedOperations.$profileId.kind',
        ),
        'serverRejectedPushOperations',
      );
      expect(
        await database.getSetting(
          'sync.lastRejectedOperations.$profileId.reason',
        ),
        'stale show progress version',
      );
      expect(
        await database.getSetting(
          'sync.lastRejectedOperations.$profileId.detail',
        ),
        'Local watched progress for "Rejected local edit" (S5 E4) was skipped because the server already had newer watch progress. The device now reflects the server copy.',
      );
      final repairedShow = await database.getEntityRow(
        table: 'shows',
        id: showId,
      );
      expect(repairedShow?['updatedAt'], 1782050400000);
      final repairedPayload =
          jsonDecode(repairedShow!['rawJson']! as String)
              as Map<String, dynamic>;
      expect(repairedPayload['currentSeason'], 5);
      expect(repairedPayload['currentEpisode'], 5);
      expect(repairedPayload['progressVersion'], 4);

      final snapshotService = HomeSnapshotService(
        database: database,
        bootstrapService: SessionBootstrapService(
          database: database,
          authState: AuthState.localUnauthenticated,
        ),
        secureSettingsService: SecureSettingsService(database: database),
      );
      final snapshot = await snapshotService.load(
        sessionOverride: SessionBootstrapResult(
          accountId: 'local',
          instanceId: 'server-1',
          mdnsName: 'mytv',
          profiles: [AppProfile(id: profileId, name: 'Rejected local edit')],
          activeProfileId: profileId,
        ),
      );

      final visiblePayload =
          jsonDecode(snapshot.shows.single.rawJson!) as Map<String, dynamic>;
      expect(visiblePayload['currentEpisode'], 5);
      expect(snapshot.rejectedSyncReport?.count, 1);
      expect(snapshot.rejectedSyncReport?.detail, contains('S5 E4'));
    });

    test(
      'skipped push pulls canonical source state and clears queue',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-source';
        final profileId = 'profile-$suffix';
        final sourceId = 'source-$suffix';
        const staleUpdatedAt = 1782046800000;
        const canonicalUpdatedAt = 1782043200000;

        await database.upsertSource(
          LocalSource(
            id: sourceId,
            profileId: profileId,
            name: 'Shared Source',
            type: 'streaming',
            isActive: false,
            updatedAt: staleUpdatedAt,
            availabilityVersion: 3,
            suspendedAt: 1782046800000,
            rawJson: jsonEncode({
              'id': sourceId,
              'profileId': profileId,
              'name': 'Shared Source',
              'type': 'streaming',
              'isActive': false,
              'availabilityVersion': 3,
              'updatedAt': staleUpdatedAt,
            }),
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'op-stale-$suffix',
            profileId: profileId,
            entityType: 'source',
            entityId: sourceId,
            action: 'update',
            createdAt: staleUpdatedAt,
            payloadJson: jsonEncode({
              'id': sourceId,
              'profileId': profileId,
              'isActive': false,
              'suspendedAt': 1782046800000,
              'baseVersions': {'availability': 2},
              'availabilityVersion': 3,
              'updatedAt': staleUpdatedAt,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: SyncClient.forTesting(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: _withSnapshot((http.Request request) async {
              if (request.url.path == '/api/sync/push') {
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'accepted': 1,
                    'applied': 0,
                    'storedOnly': 0,
                    'skipped': 1,
                    'cursor': 5,
                    'errors': [],
                  }),
                  200,
                );
              }
              if (request.url.path == '/api/sync/pull') {
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'cursor': 5,
                    'latestSequence': 5,
                    'hasMore': false,
                    'operations': [
                      {
                        'operationId': 'op-canonical-$suffix',
                        'deviceId': 'remote-device',
                        'profileId': profileId,
                        'entityType': 'source',
                        'entityId': sourceId,
                        'action': 'update',
                        'createdAt': canonicalUpdatedAt,
                        'receivedAt': canonicalUpdatedAt,
                        'sequence': 5,
                        'payload': {
                          'id': sourceId,
                          'profileId': profileId,
                          'name': 'Shared Source',
                          'type': 'streaming',
                          'isActive': true,
                          'suspendedAt': null,
                          'availabilityVersion': 4,
                          'detailsVersion': 1,
                          'relationshipVersion': 1,
                          'updatedAt': canonicalUpdatedAt,
                        },
                      },
                    ],
                  }),
                  200,
                );
              }
              return http.Response(jsonEncode({'success': true}), 200);
            }),
          ),
        );

        final pushed = (await service.pushQueuedOperations()).applied;

        expect(pushed, 1);
        final row = await database.getEntityRow(table: 'sources', id: sourceId);
        expect(row, isNotNull);
        expect(row!['isActive'], 1);
        expect(row['suspendedAt'], isNull);
        expect(row['availabilityVersion'], 4);
        final queued = await database.getQueuedOperations(profileId: profileId);
        expect(queued, isEmpty);
      },
    );

    test(
      'household opt-in uploads local-only sources and adopts household matches',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-household';
        final profileId = 'profile-$suffix';
        const localUpdatedAt = 1782032400000;
        const remoteUpdatedAt = 1782036000000;
        final localNetflixId = 'local-netflix-$suffix';
        final remoteNetflixId = 'remote-netflix-$suffix';
        final localHuluId = 'local-hulu-$suffix';
        final remoteDisneyId = 'remote-disney-$suffix';
        var sourceFetchCount = 0;
        Map<String, Object?>? pushedOperation;

        await database.upsertSource(
          LocalSource(
            id: localNetflixId,
            profileId: profileId,
            name: 'Netflix',
            type: 'streaming',
            isActive: false,
            updatedAt: localUpdatedAt,
          ),
        );
        await database.upsertSource(
          LocalSource(
            id: localHuluId,
            profileId: profileId,
            name: 'Hulu',
            type: 'streaming',
            isActive: true,
            updatedAt: localUpdatedAt,
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-netflix-$suffix',
            profileId: profileId,
            entityType: 'source',
            entityId: localNetflixId,
            action: 'create',
            createdAt: localUpdatedAt,
            payloadJson: jsonEncode({'id': localNetflixId, 'name': 'Netflix'}),
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-hulu-$suffix',
            profileId: profileId,
            entityType: 'source',
            entityId: localHuluId,
            action: 'create',
            createdAt: localUpdatedAt,
            payloadJson: jsonEncode({'id': localHuluId, 'name': 'Hulu'}),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: SyncClient.forTesting(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: _withSnapshot((http.Request request) async {
              if (request.url.path == '/api/sources') {
                sourceFetchCount++;
                final sources = [
                  {
                    'id': remoteNetflixId,
                    'profileId': '__household__',
                    'name': 'Netflix',
                    'type': 'streaming',
                    'isActive': 1,
                    'detailsVersion': 2,
                    'availabilityVersion': 2,
                    'relationshipVersion': 1,
                    'updatedAt': remoteUpdatedAt,
                  },
                  {
                    'id': remoteDisneyId,
                    'profileId': '__household__',
                    'name': 'Disney+',
                    'type': 'streaming',
                    'isActive': 1,
                    'detailsVersion': 1,
                    'availabilityVersion': 1,
                    'relationshipVersion': 1,
                    'updatedAt': remoteUpdatedAt,
                  },
                  if (sourceFetchCount > 1)
                    {
                      'id': localHuluId,
                      'profileId': '__household__',
                      'name': 'Hulu',
                      'type': 'streaming',
                      'isActive': 1,
                      'detailsVersion': 1,
                      'availabilityVersion': 1,
                      'relationshipVersion': 1,
                      'updatedAt': localUpdatedAt,
                    },
                ];
                return http.Response(jsonEncode(sources), 200);
              }
              if (request.url.path == '/api/sync/push') {
                final body = jsonDecode(request.body) as Map<String, dynamic>;
                final operations = body['operations'] as List<dynamic>;
                pushedOperation = (operations.single as Map<String, dynamic>)
                    .cast<String, Object?>();
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'accepted': 1,
                    'applied': 1,
                    'storedOnly': 0,
                    'skipped': 0,
                    'cursor': 1,
                    'errors': [],
                  }),
                  200,
                );
              }
              return http.Response(jsonEncode({'success': true}), 200);
            }),
          ),
        );

        final result = await service.mergeHouseholdSourcesOnOptIn();

        expect(result.uploaded, 1);
        expect(result.downloaded, 1);
        expect(result.replacedLocal, 1);
        expect(pushedOperation?['entityId'], localHuluId);

        final oldNetflix = await database.getEntityRow(
          table: 'sources',
          id: localNetflixId,
        );
        final remoteNetflix = await database.getEntityRow(
          table: 'sources',
          id: remoteNetflixId,
        );
        final remoteDisney = await database.getEntityRow(
          table: 'sources',
          id: remoteDisneyId,
        );
        final localHulu = await database.getEntityRow(
          table: 'sources',
          id: localHuluId,
        );
        final queued = await database.getQueuedOperations(profileId: profileId);

        expect(oldNetflix, isNull);
        expect(remoteNetflix?['profileId'], profileId);
        expect(remoteNetflix?['isActive'], 1);
        expect(remoteDisney?['profileId'], profileId);
        expect(localHulu?['profileId'], profileId);
        expect(queued, isEmpty);
      },
    );

    test(
      'source operations stay queued while source sync is disabled',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-source-gate';
        final profileId = 'profile-$suffix';
        final sourceId = 'source-$suffix';
        final showId = 'show-$suffix';
        const updatedAt = 1782032400000;
        List<dynamic>? pushedOperations;

        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-source-$suffix',
            profileId: profileId,
            entityType: 'source',
            entityId: sourceId,
            action: 'create',
            createdAt: updatedAt,
            payloadJson: jsonEncode({
              'id': sourceId,
              'name': 'Local Source',
              'type': 'streaming',
            }),
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-show-$suffix',
            profileId: profileId,
            entityType: 'show',
            entityId: showId,
            action: 'create',
            createdAt: updatedAt,
            payloadJson: jsonEncode({
              'id': showId,
              'title': 'Local Show',
              'status': 'watching',
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncSources: false,
          syncClient: SyncClient.forTesting(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: _withSnapshot((http.Request request) async {
              if (request.url.path == '/api/sync/push') {
                final body = jsonDecode(request.body) as Map<String, dynamic>;
                pushedOperations = body['operations'] as List<dynamic>;
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'accepted': 1,
                    'applied': 1,
                    'storedOnly': 0,
                    'skipped': 0,
                    'cursor': 1,
                    'errors': [],
                  }),
                  200,
                );
              }
              return http.Response(jsonEncode({'success': true}), 200);
            }),
          ),
        );

        final pushed = (await service.pushQueuedOperations()).applied;
        final queued = await database.getQueuedOperations(profileId: profileId);

        expect(pushed, 1);
        expect(pushedOperations, hasLength(1));
        expect(
          (pushedOperations!.single as Map<String, dynamic>)['entityType'],
          'show',
        );
        expect(queued, hasLength(1));
        expect(queued.single.entityType, 'source');
        expect(queued.single.entityId, sourceId);
      },
    );

    test(
      'pulled canonical source replaces same-name local duplicate',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-duplicate';
        final profileId = 'profile-$suffix';
        final localSourceId = 'local-source-$suffix';
        final remoteSourceId = 'remote-source-$suffix';
        const localUpdatedAt = 1782032400000;
        const remoteUpdatedAt = 1782036000000;

        await database.upsertSource(
          LocalSource(
            id: localSourceId,
            profileId: profileId,
            name: 'Netflix',
            type: 'streaming',
            isActive: false,
            updatedAt: localUpdatedAt,
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-duplicate-$suffix',
            profileId: profileId,
            entityType: 'source',
            entityId: localSourceId,
            action: 'create',
            createdAt: localUpdatedAt,
            payloadJson: jsonEncode({
              'id': localSourceId,
              'name': 'Netflix',
              'type': 'streaming',
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _buildSyncClient(
            profileId: profileId,
            responseBody: {
              'success': true,
              'cursor': 1,
              'latestSequence': 1,
              'hasMore': false,
              'operations': [
                {
                  'operationId': 'op-canonical-duplicate-$suffix',
                  'deviceId': 'remote-device',
                  'profileId': profileId,
                  'entityType': 'source',
                  'entityId': remoteSourceId,
                  'action': 'create',
                  'createdAt': remoteUpdatedAt,
                  'receivedAt': remoteUpdatedAt,
                  'sequence': 1,
                  'payload': {
                    'id': remoteSourceId,
                    'profileId': profileId,
                    'name': 'Netflix',
                    'type': 'streaming',
                    'isActive': true,
                    'detailsVersion': 1,
                    'availabilityVersion': 1,
                    'relationshipVersion': 1,
                    'updatedAt': remoteUpdatedAt,
                  },
                },
              ],
            },
          ),
        );

        await service.pullAndApply();

        final localDuplicate = await database.getEntityRow(
          table: 'sources',
          id: localSourceId,
        );
        final canonical = await database.getEntityRow(
          table: 'sources',
          id: remoteSourceId,
        );
        final sources = await database.getSources(profileId: profileId);
        final queued = await database.getQueuedOperations(profileId: profileId);

        expect(localDuplicate, isNull);
        expect(canonical, isNotNull);
        expect(canonical!['name'], 'Netflix');
        expect(canonical['isActive'], 1);
        expect(
          sources.where((source) => source.name == 'Netflix'),
          hasLength(1),
        );
        expect(queued, isEmpty);
      },
    );

    test(
      'skipped source push refreshes sources when pull has no canonical operation',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-refresh';
        final profileId = 'profile-$suffix';
        final localSourceId = 'local-source-$suffix';
        final remoteSourceId = 'remote-source-$suffix';
        const localUpdatedAt = 1782032400000;
        const remoteUpdatedAt = 1782036000000;
        var fetchedSources = false;

        await database.upsertSource(
          LocalSource(
            id: localSourceId,
            profileId: profileId,
            name: 'Netflix',
            type: 'streaming',
            isActive: false,
            updatedAt: localUpdatedAt,
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-duplicate-refresh-$suffix',
            profileId: profileId,
            entityType: 'source',
            entityId: localSourceId,
            action: 'create',
            createdAt: localUpdatedAt,
            payloadJson: jsonEncode({
              'id': localSourceId,
              'name': 'Netflix',
              'type': 'streaming',
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: SyncClient.forTesting(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: _withSnapshot((http.Request request) async {
              if (request.url.path == '/api/sync/push') {
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'accepted': 1,
                    'applied': 0,
                    'storedOnly': 0,
                    'skipped': 1,
                    'cursor': 10,
                    'errors': [],
                  }),
                  200,
                );
              }
              if (request.url.path == '/api/sync/pull') {
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'cursor': 10,
                    'latestSequence': 10,
                    'hasMore': false,
                    'operations': [],
                  }),
                  200,
                );
              }
              if (request.url.path == '/api/sources') {
                fetchedSources = true;
                return http.Response(
                  jsonEncode([
                    {
                      'id': remoteSourceId,
                      'profileId': '__household__',
                      'name': 'Netflix',
                      'type': 'streaming',
                      'isActive': 1,
                      'detailsVersion': 1,
                      'availabilityVersion': 1,
                      'relationshipVersion': 1,
                      'updatedAt': remoteUpdatedAt,
                    },
                  ]),
                  200,
                );
              }
              return http.Response(jsonEncode({'success': true}), 200);
            }),
          ),
        );

        final pushed = (await service.pushQueuedOperations()).applied;

        final localDuplicate = await database.getEntityRow(
          table: 'sources',
          id: localSourceId,
        );
        final canonical = await database.getEntityRow(
          table: 'sources',
          id: remoteSourceId,
        );
        final queued = await database.getQueuedOperations(profileId: profileId);

        expect(pushed, 1);
        expect(fetchedSources, isTrue);
        expect(localDuplicate, isNull);
        expect(canonical, isNotNull);
        expect(canonical!['name'], 'Netflix');
        expect(queued, isEmpty);
      },
    );

    test('seeds a selected server profile from current server rows', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-seed';
      final profileId = 'profile-$suffix';
      const updatedAt = 1782043200000;

      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: SyncClient.forTesting(
          baseUrl: 'http://localhost:3000',
          deviceId: 'test-device',
          authTokenProvider: () async => null,
          accountIdProvider: () async => 'local',
          profileIdProvider: () async => profileId,
          httpClient: _withSnapshot((request) async {
            switch (request.url.path) {
              case '/api/shows':
                return http.Response(
                  jsonEncode([
                    {
                      'id': 'show-$suffix',
                      'profileId': profileId,
                      'title': 'Server Show',
                      'status': 'watching',
                      'service': 'Hulu',
                      'updatedAt': updatedAt,
                    },
                  ]),
                  200,
                );
              case '/api/sources':
                return http.Response(
                  jsonEncode([
                    {
                      'id': 'source-$suffix',
                      'profileId': '__household__',
                      'name': 'Netflix',
                      'type': 'streaming',
                      'isActive': 1,
                      'updatedAt': updatedAt,
                    },
                  ]),
                  200,
                );
              case '/api/recommendations':
                return http.Response(
                  jsonEncode([
                    {
                      'id': 'rec-$suffix',
                      'profileId': profileId,
                      'title': 'Server Rec',
                      'recommender': 'Cathy',
                      'updatedAt': updatedAt,
                    },
                  ]),
                  200,
                );
              case '/api/contacts':
                return http.Response(
                  jsonEncode([
                    {
                      'id': 'contact-$suffix',
                      'profileId': profileId,
                      'name': 'Cathy',
                      'updatedAt': updatedAt,
                    },
                  ]),
                  200,
                );
              case '/api/share/received':
                return http.Response(jsonEncode([]), 200);
            }
            return http.Response(jsonEncode({'success': true}), 200);
          }),
        ),
      );

      final result = await service.seedFromServerSnapshot();

      final shows = await database.getShows(profileId: profileId);
      final sources = await database.getSources(profileId: profileId);
      final recommendations = await database.getRecommendations(
        profileId: profileId,
      );
      final contacts = await database.getContacts(profileId: profileId);

      expect(result.shows, 1);
      expect(result.sources, 1);
      expect(result.recommendations, 1);
      expect(result.contacts, 1);
      expect(shows.single.title, 'Server Show');
      expect(sources.single.name, 'Netflix');
      expect(sources.single.profileId, profileId);
      expect(recommendations.single.title, 'Server Rec');
      expect(contacts.single.name, 'Cathy');
    });

    test(
      'server snapshot repairs stale local show state even when local timestamp is newer',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-show-snapshot';
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const localUpdatedAt = 1782046800000;
        const serverUpdatedAt = 1782043200000;

        await database.upsertShow(
          LocalShow(
            id: showId,
            profileId: profileId,
            title: 'Foundation',
            status: 'watching',
            isArchived: false,
            updatedAt: localUpdatedAt,
            rawJson: jsonEncode({
              'id': showId,
              'profileId': profileId,
              'title': 'Foundation',
              'status': 'watching',
              'isArchived': false,
              'currentSeason': 3,
              'currentEpisode': 10,
              'updatedAt': localUpdatedAt,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _snapshotSyncClient(
            profileId: profileId,
            shows: [
              {
                'id': showId,
                'profileId': profileId,
                'title': 'Foundation',
                'status': 'completed',
                'isArchived': 1,
                'currentSeason': 3,
                'currentEpisode': 10,
                'updatedAt': serverUpdatedAt,
              },
            ],
          ),
        );

        await service.seedFromServerSnapshot();

        final row = await database.getEntityRow(table: 'shows', id: showId);
        expect(row, isNotNull);
        expect(row!['status'], 'completed');
        expect(row['isArchived'], 1);
        expect(row['updatedAt'], serverUpdatedAt);
        final raw =
            jsonDecode(row['rawJson'] as String) as Map<String, dynamic>;
        expect(raw['currentSeason'], 3);
        expect(raw['currentEpisode'], 10);
      },
    );

    test(
      'server snapshot does not overwrite pending local show edits',
      () async {
        final suffix =
            '${DateTime.now().microsecondsSinceEpoch}-show-snapshot-pending';
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const localUpdatedAt = 1782046800000;
        const serverUpdatedAt = 1782043200000;

        await database.upsertShow(
          LocalShow(
            id: showId,
            profileId: profileId,
            title: 'Foundation',
            status: 'watching',
            isArchived: false,
            updatedAt: localUpdatedAt,
            rawJson: jsonEncode({
              'id': showId,
              'profileId': profileId,
              'title': 'Foundation',
              'status': 'watching',
              'isArchived': false,
              'updatedAt': localUpdatedAt,
            }),
          ),
        );
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'pending-show-$suffix',
            profileId: profileId,
            entityType: 'show',
            entityId: showId,
            action: 'update',
            createdAt: localUpdatedAt,
            payloadJson: jsonEncode({
              'id': showId,
              'profileId': profileId,
              'status': 'watching',
              'isArchived': false,
              'updatedAt': localUpdatedAt,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _snapshotSyncClient(
            profileId: profileId,
            shows: [
              {
                'id': showId,
                'profileId': profileId,
                'title': 'Foundation',
                'status': 'completed',
                'isArchived': 1,
                'updatedAt': serverUpdatedAt,
              },
            ],
          ),
        );

        await service.seedFromServerSnapshot();

        final row = await database.getEntityRow(table: 'shows', id: showId);
        expect(row, isNotNull);
        expect(row!['status'], 'watching');
        expect(row['isArchived'], 0);
        expect(row['updatedAt'], localUpdatedAt);
      },
    );

    test(
      'authoritative server snapshot repairs stale local source state',
      () async {
        final suffix =
            '${DateTime.now().microsecondsSinceEpoch}-source-snapshot';
        final profileId = 'profile-$suffix';
        final sourceId = 'source-$suffix';
        const localUpdatedAt = 1782046800000;
        const serverUpdatedAt = 1782043200000;

        await database.upsertSource(
          LocalSource(
            id: sourceId,
            profileId: profileId,
            name: 'Netflix',
            type: 'streaming',
            isActive: false,
            updatedAt: localUpdatedAt,
            availabilityVersion: 3,
            suspendedAt: localUpdatedAt,
            rawJson: jsonEncode({
              'id': sourceId,
              'profileId': profileId,
              'name': 'Netflix',
              'type': 'streaming',
              'isActive': false,
              'availabilityVersion': 3,
              'suspendedAt': localUpdatedAt,
              'updatedAt': localUpdatedAt,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _snapshotSyncClient(
            profileId: profileId,
            sources: [
              {
                'id': sourceId,
                'profileId': profileId,
                'name': 'Netflix',
                'type': 'streaming',
                'isActive': 1,
                'suspendedAt': null,
                'availabilityVersion': 4,
                'updatedAt': serverUpdatedAt,
              },
            ],
          ),
        );

        await service.seedFromServerSnapshot(authoritative: true);

        final row = await database.getEntityRow(table: 'sources', id: sourceId);
        expect(row, isNotNull);
        expect(row!['isActive'], 1);
        expect(row['suspendedAt'], isNull);
        expect(row['updatedAt'], serverUpdatedAt);
      },
    );

    test(
      'authoritative server snapshot prunes rows missing from the server',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-prune';
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';

        await database.upsertShow(
          LocalShow(
            id: showId,
            profileId: profileId,
            title: 'Deleted on server',
            status: 'watching',
            updatedAt: 1782032400000,
            rawJson: jsonEncode({
              'id': showId,
              'profileId': profileId,
              'title': 'Deleted on server',
              'updatedAt': 1782032400000,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _snapshotSyncClient(profileId: profileId),
        );

        final result = await service.seedFromServerSnapshot(
          authoritative: true,
        );

        expect(result.prunedShows, 1);
        expect(await database.getEntityRow(table: 'shows', id: showId), isNull);
      },
    );

    // Receipts are only ever added: a seed (even an authoritative one) and
    // a pulled create both insert, a replay changes nothing, and a local
    // receipt the server has not listed yet stays.
    test(
      'received records are added from the server and never pruned',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-received';
        final profileId = 'profile-$suffix';
        Map<String, Object?> receipt(String id, String title) => {
          'id': id,
          'profileId': profileId,
          'contactId': 'contact-alice',
          'friendProfileId': 'alice-profile',
          'receivedAt': 1782864000000,
          'tmdbId': null,
          'title': title,
        };
        await database.insertReceivedRecommendation(
          LocalReceivedRecommendation.fromRow(
            receipt('local-$suffix', 'Local'),
          ),
        );

        final seeded = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _snapshotSyncClient(
            profileId: profileId,
            received: [receipt('server-$suffix', 'Server')],
          ),
        );
        await seeded.seedFromServerSnapshot(authoritative: true);

        final pulled = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          syncClient: _buildSyncClient(
            profileId: profileId,
            responseBody: {
              'cursor': 2,
              'latestSequence': 2,
              'hasMore': false,
              'operations': [
                for (final (sequence, id) in [
                  (1, 'pulled-$suffix'),
                  (2, 'pulled-$suffix'),
                ])
                  {
                    'sequence': sequence,
                    'operationId': 'op-$sequence-$suffix',
                    'profileId': profileId,
                    'deviceId': '__server__',
                    'entityType': 'received',
                    'entityId': id,
                    'action': 'create',
                    'payload': receipt(id, 'Pulled $sequence'),
                    'createdAt': 1782864000000,
                    'receivedAt': 1782864000000,
                  },
              ],
            },
          ),
        );
        await pulled.pullAndApply();

        final stored = await database.getReceivedRecommendations(
          profileId: profileId,
          friendProfileId: 'alice-profile',
        );
        expect(stored.map((row) => row.title).toSet(), {
          'Local',
          'Server',
          'Pulled 1',
        });
      },
    );

    // Sent rows are create-only like receipts: a seed and a pulled create
    // both insert, a replay changes nothing, and a local row stays.
    test('sent records are added from the server and never pruned', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-sent';
      final profileId = 'profile-$suffix';
      Map<String, Object?> sentRow(String id, String title) => {
        'id': id,
        'profileId': profileId,
        'friendProfileId': 'alice-profile',
        'sentAt': 1782864000000,
        'tmdbId': null,
        'title': title,
      };
      await database.insertSentRecommendation(
        LocalSentRecommendation.fromRow(sentRow('local-$suffix', 'Local')),
      );

      final seeded = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _snapshotSyncClient(
          profileId: profileId,
          sent: [sentRow('server-$suffix', 'Server')],
        ),
      );
      await seeded.seedFromServerSnapshot(authoritative: true);

      final pulled = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _buildSyncClient(
          profileId: profileId,
          responseBody: {
            'cursor': 2,
            'latestSequence': 2,
            'hasMore': false,
            'operations': [
              for (final sequence in [1, 2])
                {
                  'sequence': sequence,
                  'operationId': 'op-$sequence-$suffix',
                  'profileId': profileId,
                  'deviceId': '__server__',
                  'entityType': 'sent',
                  'entityId': 'pulled-$suffix',
                  'action': 'create',
                  'payload': sentRow('pulled-$suffix', 'Pulled $sequence'),
                  'createdAt': 1782864000000,
                  'receivedAt': 1782864000000,
                },
            ],
          },
        ),
      );
      await pulled.pullAndApply();

      final stored = await database.getSentRecommendations(
        profileId: profileId,
      );
      expect(stored.map((row) => row.title).toSet(), {
        'Local',
        'Server',
        'Pulled 1',
      });
    });

    // Recommender rows are added from the snapshot and pulls, and only for a
    // parent the device has; an authoritative pass removes the ones the
    // server no longer has, unless their create is still queued here.
    test('recommender rows follow the server, and need their parent', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-recommender';
      final profileId = 'profile-$suffix';
      final showId = 'show-$suffix';
      final showRow = {
        'id': showId,
        'profileId': profileId,
        'title': 'Andor',
        'status': 'watching',
        'updatedAt': 1000,
      };
      await database.upsertShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Andor',
          status: 'watching',
          updatedAt: 1000,
          rawJson: jsonEncode(showRow),
        ),
      );
      Map<String, Object?> row(String name, {String? parentId}) => {
        'id': 'show:${parentId ?? showId}:name:${name.toLowerCase()}',
        'profileId': profileId,
        'parentKind': 'show',
        'parentId': parentId ?? showId,
        'contactId': null,
        'name': name,
        'createdAt': 1000,
      };
      Future<Set<String>> stored() async => {
        for (final r in await database.getRecommenders(profileId: profileId))
          r.name,
      };
      for (final name in ['Dropped', 'Queued']) {
        await database.insertRecommender(LocalRecommender.fromRow(row(name)));
      }
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'queued-$suffix',
          profileId: profileId,
          entityType: 'recommender',
          entityId: row('Queued')['id'] as String,
          action: 'create',
          payloadJson: jsonEncode(row('Queued')),
          createdAt: 1000,
        ),
      );

      final seeded = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _snapshotSyncClient(
          profileId: profileId,
          shows: [showRow],
          recommenders: [
            row('Server'),
            row('Orphan', parentId: 'gone-$suffix'),
          ],
        ),
      );
      await seeded.seedFromServerSnapshot(authoritative: true);
      expect(await stored(), {'Queued', 'Server'});

      final pulled = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _buildSyncClient(
          profileId: profileId,
          responseBody: {
            'cursor': 2,
            'latestSequence': 2,
            'hasMore': false,
            'operations': [
              {
                'sequence': 1,
                'operationId': 'op-1-$suffix',
                'profileId': profileId,
                'deviceId': 'other-device',
                'entityType': 'recommender',
                'entityId': row('Pulled')['id'],
                'action': 'create',
                'payload': row('Pulled'),
                'createdAt': 2000,
                'receivedAt': 2000,
              },
              {
                'sequence': 2,
                'operationId': 'op-2-$suffix',
                'profileId': profileId,
                'deviceId': 'other-device',
                'entityType': 'recommender',
                'entityId': row('Server')['id'],
                'action': 'delete',
                'payload': {'id': row('Server')['id']},
                'createdAt': 2000,
                'receivedAt': 2000,
              },
            ],
          },
        ),
      );
      await pulled.pullAndApply();
      expect(await stored(), {'Queued', 'Pulled'});
    });

    test('joining a profile stores its recommender rows', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-join';
      final profileId = 'profile-$suffix';
      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _snapshotSyncClient(profileId: profileId),
      );
      await service.storeJoinedSnapshot(
        ProfileSnapshot(
          shows: [
            {
              'id': 'show-$suffix',
              'title': 'Andor',
              'status': 'watching',
              'updatedAt': 1000,
            },
          ],
          sources: const [],
          recommendations: const [],
          contacts: const [],
          received: const [],
          recommenders: [
            {
              'id': 'show:show-$suffix:name:pat',
              'profileId': profileId,
              'parentKind': 'show',
              'parentId': 'show-$suffix',
              'contactId': null,
              'name': 'Pat',
              'createdAt': 1000,
            },
          ],
          cursor: 3,
          generations: const SyncGenerations(profile: 0, householdSources: 0),
        ),
        settings: const {},
      );
      final stored = await database.getRecommenders(profileId: profileId);
      expect(stored.map((row) => row.name), ['Pat']);
    });

    // TMDB details are cache data: the server's copy replaces the device's
    // even when the row is not newer, and a row without any keeps the
    // device's.
    test('the snapshot takes the server\'s recommendation details, and a '
        'row without details keeps the device\'s', () async {
      final suffix = '${DateTime.now().microsecondsSinceEpoch}-rec-details';
      final profileId = 'profile-$suffix';
      Map<String, Object?> row(
        String id, {
        Object? tmdbData,
        int updatedAt = 1000,
      }) => {
        'id': id,
        'profileId': profileId,
        'title': id,
        'tmdbId': 1,
        'tmdbData': tmdbData,
        'updatedAt': updatedAt,
      };
      for (final id in ['refreshed', 'kept']) {
        await database.upsertRecommendation(
          LocalRecommendation(
            id: '$id-$suffix',
            profileId: profileId,
            title: id,
            updatedAt: 1000,
            rawJson: jsonEncode(row(id, tmdbData: {'vote_average': 7.0})),
          ),
        );
      }

      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: profileId,
        syncClient: _snapshotSyncClient(
          profileId: profileId,
          recommendations: [
            // Older than the device's row, as after a server refresh, which
            // leaves updatedAt alone. Sent as an object, as for shows.
            row(
              'refreshed-$suffix',
              tmdbData: {'vote_average': 8.5},
              updatedAt: 500,
            ),
            row('kept-$suffix'),
          ],
        ),
      );
      await service.seedFromServerSnapshot();

      final stored = {
        for (final r in await database.getRecommendations(profileId: profileId))
          r.id: r,
      };
      expect(stored['refreshed-$suffix']!.tmdbData, {'vote_average': 8.5});
      expect(stored['kept-$suffix']!.tmdbData, {'vote_average': 7.0});

      // An authoritative seed replaces the row, and still keeps the details.
      await service.seedFromServerSnapshot(authoritative: true);
      final again = await database.getRecommendations(profileId: profileId);
      expect(again.firstWhere((r) => r.id == 'kept-$suffix').tmdbData, {
        'vote_average': 7.0,
      });
    });

    group('pushing', () {
      Future<String> queueShowUpdates(int count) async {
        final profileId = 'profile-${DateTime.now().microsecondsSinceEpoch}';
        for (var index = 0; index < count; index++) {
          await database.enqueueOperation(
            LocalSyncQueueItem(
              operationId: 'op-$profileId-$index',
              profileId: profileId,
              entityType: 'show',
              entityId: 'show-$index',
              action: 'update',
              payloadJson: jsonEncode({'id': 'show-$index', 'rating': 1}),
              createdAt: 1782046800000 + index,
            ),
          );
        }
        return profileId;
      }

      SyncClient client(
        String profileId,
        Future<http.Response> Function(http.Request request) handler,
      ) => SyncClient.forTesting(
        baseUrl: 'http://localhost:3000',
        deviceId: 'test-device',
        authTokenProvider: () async => null,
        accountIdProvider: () async => 'local',
        profileIdProvider: () async => profileId,
        httpClient: _withSnapshot(handler),
      );

      http.Response pushAnswer(int sent, {int skipped = 0}) => http.Response(
        jsonEncode({
          'success': true,
          'accepted': sent - skipped,
          'applied': sent - skipped,
          'storedOnly': 0,
          'skipped': skipped,
          'cursor': 20,
          'errors': [],
        }),
        200,
      );

      test('sends every queued change, a batch at a time', () async {
        final profileId = await queueShowUpdates(5);
        final batches = <int>[];
        final service = LocalSyncService(
          database: database,
          cursor: 0,
          profileId: profileId,
          batchSize: 2,
          syncClient: client(profileId, (request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final sent = (body['operations'] as List).length;
            batches.add(sent);
            return pushAnswer(sent);
          }),
        );

        final pushed = await service.pushQueuedOperations();

        expect(batches, [2, 2, 1]);
        expect(pushed.applied, 5);
        expect(
          (await database.getCounts(profileId: profileId)).queuedOperations,
          0,
        );
      });

      test('the pull after skipped changes starts from the device\'s cursor, '
          'and moves it on', () async {
        final profileId = await queueShowUpdates(1);
        final pulledSince = <String?>[];
        final service = LocalSyncService(
          database: database,
          cursor: 7,
          profileId: profileId,
          syncClient: client(profileId, (request) async {
            if (request.url.path == '/api/sync/pull') {
              pulledSince.add(request.url.queryParameters['since']);
              return http.Response(
                jsonEncode({
                  'success': true,
                  'cursor': 9,
                  'latestSequence': 9,
                  'hasMore': false,
                  'operations': [],
                }),
                200,
              );
            }
            // Already taken, from a send whose answer was lost.
            return pushAnswer(1, skipped: 1);
          }),
        );

        await service.pushQueuedOperations();

        expect(pulledSince, ['7']);
        expect(service.cursor, 9);
      });
    });
  });
}

SyncClient _buildSyncClient({
  required String profileId,
  required Map<String, Object?> responseBody,
}) {
  return SyncClient.forTesting(
    baseUrl: 'http://localhost:3000',
    deviceId: 'test-device',
    authTokenProvider: () async => null,
    accountIdProvider: () async => 'local',
    profileIdProvider: () async => profileId,
    httpClient: _withSnapshot((http.Request request) async {
      if (request.url.path == '/api/sync/pull') {
        return http.Response(jsonEncode(responseBody), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    }),
  );
}

SyncClient _snapshotSyncClient({
  required String profileId,
  List<Map<String, Object?>> shows = const [],
  List<Map<String, Object?>> sources = const [],
  List<Map<String, Object?>> recommendations = const [],
  List<Map<String, Object?>> received = const [],
  List<Map<String, Object?>> sent = const [],
  List<Map<String, Object?>> recommenders = const [],
}) {
  return SyncClient.forTesting(
    baseUrl: 'http://localhost:3000',
    deviceId: 'test-device',
    authTokenProvider: () async => null,
    accountIdProvider: () async => 'local',
    profileIdProvider: () async => profileId,
    httpClient: _withSnapshot((http.Request request) async {
      switch (request.url.path) {
        case '/api/shows':
          return http.Response(jsonEncode(shows), 200);
        case '/api/sources':
          return http.Response(jsonEncode(sources), 200);
        case '/api/recommendations':
          return http.Response(jsonEncode(recommendations), 200);
        case '/api/contacts':
          return http.Response(jsonEncode([]), 200);
        case '/api/share/received':
          return http.Response(jsonEncode(received), 200);
        case '/api/share/sent':
          return http.Response(jsonEncode(sent), 200);
        case _recommendersPath:
          return http.Response(jsonEncode(recommenders), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    }),
  );
}

/// No route lists recommender rows; mocks answer this path for the
/// snapshot's `recommenders`.
const _recommendersPath = '/test/recommenders';

/// A mock that also answers `GET /api/sync/snapshot`, from what [handler]
/// answers for the list routes the snapshot gathers, so mocks written per
/// route serve both.
MockClient _withSnapshot(Future<http.Response> Function(http.Request) handler) {
  return MockClient((request) async {
    if (request.url.path != '/api/sync/snapshot') return handler(request);
    Future<List<Object?>> rows(String path) async {
      final response = await handler(
        http.Request('GET', request.url.replace(path: path)),
      );
      final decoded = jsonDecode(response.body);
      return decoded is List ? decoded : const [];
    }

    return http.Response(
      jsonEncode({
        'success': true,
        'shows': await rows('/api/shows'),
        'sources': await rows('/api/sources'),
        'recommendations': await rows('/api/recommendations'),
        'contacts': await rows('/api/contacts'),
        'received': await rows('/api/share/received'),
        'sent': await rows('/api/share/sent'),
        'recommenders': await rows(_recommendersPath),
        'cursor': 0,
        'generations': {'profile': 0, 'householdSources': 0},
      }),
      200,
    );
  });
}
