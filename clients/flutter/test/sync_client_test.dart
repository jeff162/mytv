import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/scheduler/task_error_policy.dart';
import 'package:mytv_flutter/src/sync/sync_client.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

void main() {
  SyncClient buildClient(http.Response Function(http.Request) handler) {
    return SyncClient.forTesting(
      baseUrl: 'http://localhost:3000',
      deviceId: 'test-device',
      authTokenProvider: () async => null,
      accountIdProvider: () async => 'local',
      profileIdProvider: () async => 'profile-1',
      httpClient: MockClient((request) async => handler(request)),
    );
  }

  group('SyncClient', () {
    test('wraps HTML sync responses in a sync client exception', () async {
      final client = buildClient(
        (_) => http.Response('<!DOCTYPE html><html></html>', 200),
      );

      await expectLater(
        client.pushOperations(operations: const [], cursor: 0),
        throwsA(
          isA<SyncClientException>()
              .having((error) => error.statusCode, 'statusCode', 200)
              .having(
                (error) => error.message,
                'message',
                contains('received HTML'),
              ),
        ),
      );
    });

    test('reports valid JSON object sync responses as successful', () async {
      final client = buildClient(
        (_) => http.Response(jsonEncode({'success': true}), 200),
      );

      await expectLater(
        client.pushOperations(operations: const [], cursor: 0),
        completes,
      );
    });

    test('parses sync push counts and errors', () async {
      final client = buildClient(
        (_) => http.Response(
          jsonEncode({
            'success': true,
            'accepted': 2,
            'applied': 1,
            'storedOnly': 0,
            'skipped': 1,
            'cursor': 42,
            'snapshotRequired': true,
            'errors': [
              {'operationId': 'op-invalid', 'error': 'bad payload'},
            ],
          }),
          200,
        ),
      );

      final response = await client.pushOperations(
        operations: const [],
        cursor: 0,
      );

      expect(response.accepted, 2);
      expect(response.applied, 1);
      expect(response.skipped, 1);
      expect(response.cursor, 42);
      expect(response.snapshotRequired, isTrue);
      expect(response.needsReconcilePull, isTrue);
      expect(response.errorOperationIds, {'op-invalid'});
    });

    test('parses stale cursor recovery marker from sync pulls', () async {
      final client = buildClient(
        (_) => http.Response(
          jsonEncode({
            'success': true,
            'cursor': 12,
            'latestSequence': 12,
            'hasMore': false,
            'snapshotRequired': true,
            'operations': [],
          }),
          200,
        ),
      );

      final response = await client.pullOperations(since: 1);

      expect(response.cursor, 12);
      expect(response.latestSequence, 12);
      expect(response.snapshotRequired, isTrue);
    });

    test(
      'a household client names the household log on sync requests',
      () async {
        final requests = <Uri>[];
        final client = SyncClient.forTesting(
          baseUrl: 'http://localhost:3000',
          deviceId: 'test-device',
          authTokenProvider: () async => null,
          accountIdProvider: () async => 'local',
          profileIdProvider: () async => 'profile-1',
          household: true,
          httpClient: MockClient((request) async {
            requests.add(request.url);
            return http.Response(
              jsonEncode({
                'success': true,
                'cursor': 0,
                'latestSequence': 0,
                'generations': {'profile': 0, 'householdSources': 0},
              }),
              200,
            );
          }),
        );

        await client.registerDevice(name: 'Phone');
        await client.updateCursor(cursor: 3);
        await client.fetchSnapshot();
        await client.pushOperations(operations: const [], cursor: 3);
        await client.pullOperations(since: 3);
        await client.fetchGenerations();

        expect(
          [for (final url in requests) url.queryParameters['scope']],
          [
            'household',
            'household',
            'household',
            'household',
            'household',
            null,
          ],
        );
        expect(requests[4].queryParameters['since'], '3');
      },
    );

    test('reads a profile snapshot with its cursor and generations', () async {
      final client = buildClient((request) {
        if (request.url.path == '/api/sync/snapshot') {
          return http.Response(
            jsonEncode({
              'success': true,
              'shows': [
                {'id': 'show-1', 'title': 'Severance'},
              ],
              'sources': [],
              'recommendations': [
                {'id': 'rec-1', 'title': 'Dark'},
              ],
              'contacts': [
                {'id': 'contact-1', 'name': 'Cathy'},
              ],
              'received': [],
              'cursor': 12,
              'generations': {'profile': 2, 'householdSources': 0},
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 404);
      });

      final snapshot = await client.fetchSnapshot();

      expect(snapshot.shows.single['title'], 'Severance');
      expect(snapshot.recommendations.single['title'], 'Dark');
      expect(snapshot.contacts.single['name'], 'Cathy');
      expect(snapshot.cursor, 12);
      expect(snapshot.generations.profile, 2);
    });

    test(
      'sends local recommendations to selected household profiles',
      () async {
        late http.Request capturedRequest;
        final client = buildClient((request) {
          capturedRequest = request;
          return http.Response(
            jsonEncode({
              'success': true,
              'sent': [
                {'profileId': 'profile-2', 'showCount': 1},
              ],
              'skipped': ['profile-3'],
            }),
            200,
          );
        });

        final result = await client.sendLocalRecommendations(
          shows: const {
            'show-1': ShareBundleShow(
              title: 'Severance',
              mediaType: MediaType.tv,
              service: 'Apple TV+',
              tmdbId: 95396,
            ),
          },
          recipientProfileIds: const ['profile-2', 'profile-3'],
        );

        final body = jsonDecode(capturedRequest.body) as Map<String, dynamic>;
        expect(capturedRequest.url.path, '/api/share/send-local');
        expect(capturedRequest.headers['x-account-id'], 'local');
        expect(capturedRequest.headers['x-profile-id'], 'profile-1');
        // The send carries the show, keyed by this device's id for it.
        expect(body['shows'], [
          {
            'id': 'show-1',
            'title': 'Severance',
            'service': 'Apple TV+',
            'mediaType': 'tv',
            'tmdbId': 95396,
            'posterUrl': null,
          },
        ]);
        expect(body['recipientProfileIds'], ['profile-2', 'profile-3']);
        expect(result.sent, [(profileId: 'profile-2', showCount: 1)]);
        expect(result.skipped, ['profile-3']);
      },
    );
  });

  group('TaskErrorPolicy', () {
    test('defers sync client HTML response failures', () {
      final error = SyncClientException(
        'Expected JSON from /api/sync/push but received HTML. Check that the server URL points to the MyTV API server, not a web/dev frontend.',
        200,
      );

      expect(TaskErrorPolicy.isLikelyOfflineError(error), isTrue);
    });
  });
}
