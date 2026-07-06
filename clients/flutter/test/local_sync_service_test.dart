import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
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
