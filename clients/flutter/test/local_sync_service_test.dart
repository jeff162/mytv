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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalSyncService conflict handling', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = LocalDatabase.instance;
      await database.initialize();
    });

    test(
      'older pulled show update does not overwrite newer local row',
      () async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const localUpdatedAt = '2026-06-21T12:00:00.000Z';
        const remoteUpdatedAt = '2026-06-21T10:00:00.000Z';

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
      const localUpdatedAt = '2026-06-21T12:00:00.000Z';
      const remoteDeletedAt = '2026-06-21T10:00:00.000Z';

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

    test(
      'pull result reports when server requires snapshot recovery',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-stale-cursor';
        final profileId = 'profile-$suffix';

        final service = LocalSyncService(
          database: database,
          profileId: profileId,
          syncClient: _buildSyncClient(
            profileId: profileId,
            responseBody: {
              'success': true,
              'cursor': 12,
              'latestSequence': 12,
              'hasMore': false,
              'firstRetainedSequence': 10,
              'snapshotRequired': true,
              'deviceInactive': true,
              'operations': [],
            },
          ),
        );

        final result = await service.pullAndApply(since: 1);

        expect(result.cursor, 12);
        expect(result.latestSequence, 12);
        expect(result.appliedCount, 0);
        expect(result.snapshotRequired, isTrue);
        expect(result.deviceInactive, isTrue);
      },
    );

    test(
      'inactive device push discards queued operations with report',
      () async {
        final suffix = '${DateTime.now().microsecondsSinceEpoch}-inactive-push';
        final profileId = 'profile-$suffix';
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'queued-inactive-$suffix',
            profileId: profileId,
            entityType: 'show',
            entityId: 'show-$suffix',
            action: 'update',
            payloadJson: jsonEncode({
              'id': 'show-$suffix',
              'profileId': profileId,
              'title': 'Stale local edit',
              'updatedAt': '2026-06-21T13:00:00.000Z',
            }),
            createdAt: '2026-06-21T13:00:00.000Z',
          ),
        );

        final service = LocalSyncService(
          database: database,
          profileId: profileId,
          syncClient: SyncClient(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: MockClient((http.Request request) async {
              if (request.url.path == '/api/sync/push') {
                return http.Response(
                  jsonEncode({
                    'success': true,
                    'accepted': 0,
                    'applied': 0,
                    'storedOnly': 0,
                    'skipped': 1,
                    'cursor': 12,
                    'deviceInactive': true,
                    'snapshotRequired': true,
                    'errors': [
                      {
                        'operationId': 'queued-inactive-$suffix',
                        'error': 'device inactive; snapshot required',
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

        final pushed = await service.pushQueuedOperations();

        final counts = await database.getCounts(profileId: profileId);
        expect(pushed, 0);
        expect(counts.queuedOperations, 0);
        expect(
          await database.getSetting(
            'sync.lastRejectedOperations.$profileId.kind',
          ),
          'inactiveDevicePushRejected',
        );
        expect(
          await database.getSetting(
            'sync.lastRejectedOperations.$profileId.count',
          ),
          '1',
        );
        expect(
          await database.getSetting(
            'sync.lastRejectedOperations.$profileId.reason',
          ),
          'device inactive; snapshot required',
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
          updatedAt: '2026-06-21T13:00:00.000Z',
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Rejected local edit',
            'status': 'watching',
            'service': 'Hulu',
            'currentSeason': 5,
            'currentEpisode': 4,
            'updatedAt': '2026-06-21T13:00:00.000Z',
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
            'updatedAt': '2026-06-21T13:00:00.000Z',
          }),
          createdAt: '2026-06-21T13:00:00.000Z',
        ),
      );

      final service = LocalSyncService(
        database: database,
        profileId: profileId,
        syncClient: SyncClient(
          baseUrl: 'http://localhost:3000',
          deviceId: 'test-device',
          authTokenProvider: () async => null,
          accountIdProvider: () async => 'local',
          profileIdProvider: () async => profileId,
          httpClient: MockClient((http.Request request) async {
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
                    'updatedAt': '2026-06-21T14:00:00.000Z',
                    'progressVersion': 4,
                  },
                ]),
                200,
              );
            }
            if (request.url.path == '/api/sources' ||
                request.url.path == '/api/recommendations' ||
                request.url.path == '/api/contacts') {
              return http.Response(jsonEncode([]), 200);
            }
            return http.Response(jsonEncode({'success': true}), 200);
          }),
        ),
      );

      final pushed = await service.pushQueuedOperations();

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
      expect(repairedShow?['updatedAt'], '2026-06-21T14:00:00.000Z');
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
          authorizationRequired: false,
          accountId: 'local',
          instanceId: 'server-1',
          mdnsName: 'mytv',
          profiles: [
            AppProfile(id: profileId, name: 'Rejected local edit'),
          ],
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
        const staleUpdatedAt = '2026-06-21T13:00:00.000Z';
        const canonicalUpdatedAt = '2026-06-21T12:00:00.000Z';

        await database.upsertSource(
          LocalSource(
            id: sourceId,
            profileId: profileId,
            name: 'Shared Source',
            type: 'streaming',
            isActive: false,
            updatedAt: staleUpdatedAt,
            availabilityVersion: 3,
            suspendedAt: '2026-06-21T13:00:00.000Z',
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
              'suspendedAt': '2026-06-21T13:00:00.000Z',
              'baseVersions': {'availability': 2},
              'availabilityVersion': 3,
              'updatedAt': staleUpdatedAt,
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
          profileId: profileId,
          syncClient: SyncClient(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: MockClient((http.Request request) async {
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

        final pushed = await service.pushQueuedOperations();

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
        const localUpdatedAt = '2026-06-21T09:00:00.000Z';
        const remoteUpdatedAt = '2026-06-21T10:00:00.000Z';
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
          profileId: profileId,
          syncClient: SyncClient(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: MockClient((http.Request request) async {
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
        const updatedAt = '2026-06-21T09:00:00.000Z';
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
          profileId: profileId,
          syncSources: false,
          syncClient: SyncClient(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: MockClient((http.Request request) async {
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

        final pushed = await service.pushQueuedOperations();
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
        const localUpdatedAt = '2026-06-21T09:00:00.000Z';
        const remoteUpdatedAt = '2026-06-21T10:00:00.000Z';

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
        const localUpdatedAt = '2026-06-21T09:00:00.000Z';
        const remoteUpdatedAt = '2026-06-21T10:00:00.000Z';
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
          profileId: profileId,
          syncClient: SyncClient(
            baseUrl: 'http://localhost:3000',
            deviceId: 'test-device',
            authTokenProvider: () async => null,
            accountIdProvider: () async => 'local',
            profileIdProvider: () async => profileId,
            httpClient: MockClient((http.Request request) async {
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

        final pushed = await service.pushQueuedOperations();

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
      const updatedAt = '2026-06-21T12:00:00.000Z';

      final service = LocalSyncService(
        database: database,
        profileId: profileId,
        syncClient: SyncClient(
          baseUrl: 'http://localhost:3000',
          deviceId: 'test-device',
          authTokenProvider: () async => null,
          accountIdProvider: () async => 'local',
          profileIdProvider: () async => profileId,
          httpClient: MockClient((request) async {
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
        const localUpdatedAt = '2026-06-21T13:00:00.000Z';
        const serverUpdatedAt = '2026-06-21T12:00:00.000Z';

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
        const localUpdatedAt = '2026-06-21T13:00:00.000Z';
        const serverUpdatedAt = '2026-06-21T12:00:00.000Z';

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
        const localUpdatedAt = '2026-06-21T13:00:00.000Z';
        const serverUpdatedAt = '2026-06-21T12:00:00.000Z';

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
            updatedAt: '2026-06-21T09:00:00.000Z',
            rawJson: jsonEncode({
              'id': showId,
              'profileId': profileId,
              'title': 'Deleted on server',
              'updatedAt': '2026-06-21T09:00:00.000Z',
            }),
          ),
        );

        final service = LocalSyncService(
          database: database,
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
  });
}

SyncClient _buildSyncClient({
  required String profileId,
  required Map<String, Object?> responseBody,
}) {
  return SyncClient(
    baseUrl: 'http://localhost:3000',
    deviceId: 'test-device',
    authTokenProvider: () async => null,
    accountIdProvider: () async => 'local',
    profileIdProvider: () async => profileId,
    httpClient: MockClient((http.Request request) async {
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
}) {
  return SyncClient(
    baseUrl: 'http://localhost:3000',
    deviceId: 'test-device',
    authTokenProvider: () async => null,
    accountIdProvider: () async => 'local',
    profileIdProvider: () async => profileId,
    httpClient: MockClient((http.Request request) async {
      switch (request.url.path) {
        case '/api/shows':
          return http.Response(jsonEncode(shows), 200);
        case '/api/sources':
          return http.Response(jsonEncode(sources), 200);
        case '/api/recommendations':
        case '/api/contacts':
          return http.Response(jsonEncode([]), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    }),
  );
}
