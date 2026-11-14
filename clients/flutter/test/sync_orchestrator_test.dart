import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_service.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
    // flutter_test answers every real HTTP request with an error, so any
    // sync attempt fails.
    await database.saveClientConfig(
      const ClientAppConfig(
        serverBaseUrl: 'http://mytv.local:3000',
        useMdnsDiscovery: false,
      ),
    );
  });

  SyncOrchestrator orchestratorFor(String profileId) => SyncOrchestrator(
    database: database,
    authService: AuthService(database: database),
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => profileId,
  );

  Future<void> saveProfiles({
    required List<String> local,
    required List<String> server,
  }) async {
    String encode(List<String> ids) => jsonEncode([
      for (final id in ids) {'id': id, 'name': id, 'originKind': 'device'},
    ]);
    await database.setSetting(
      key: 'session.localProfilesJson',
      value: encode(local),
    );
    await database.setSetting(
      key: 'session.serverProfilesJson',
      value: encode(server),
    );
  }

  test('a device-only profile is not synced', () async {
    await saveProfiles(local: ['local-1'], server: ['server-1']);

    // Completes without touching the network, which would fail.
    await orchestratorFor('local-1').synchronizeNow();
    final seeded = await orchestratorFor(
      'local-1',
    ).bootstrapActiveProfileFromServer();
    expect(seeded.shows, 0);
  });

  test('a profile on the server is synced', () async {
    await saveProfiles(local: [], server: ['local-1']);

    await expectLater(
      orchestratorFor('local-1').synchronizeNow(),
      throwsA(anything),
    );
  });

  test('a profile deleted on the server goes back to this device', () async {
    // Fiona was added to the server, her show was sent and cleared from
    // the queue, and then she was deleted on the web.
    await saveProfiles(local: [], server: ['fiona']);
    await database.upsertShow(
      LocalShow(
        id: 'show-1',
        profileId: 'fiona',
        title: 'Severance',
        status: 'watching',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'id': 'show-1',
          'title': 'Severance',
          'currentSeason': 2,
          'currentEpisode': 3,
          'baseVersions': {'progress': 4},
        }),
      ),
    );
    var requests = 0;
    AppProfile? removed;
    final orchestrator = SyncOrchestrator(
      database: database,
      authService: AuthService(database: database),
      deviceIdProvider: () async => 'device-1',
      profileIdProvider: () async => 'fiona',
      onProfileRemovedFromServer: (profile) => removed = profile,
      httpClient: MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode({
            'error': "This profile isn't on this server.",
            'profileNotFound': true,
          }),
          404,
        );
      }),
    );

    await orchestrator.synchronizeNow();

    expect(removed?.id, 'fiona');
    expect(
      await SessionBootstrapService.isDeviceOnlyProfile(database, 'fiona'),
      isTrue,
    );
    // Her show is queued again, so adding her back sends it.
    final queued = await database.getQueuedOperations(profileId: 'fiona');
    expect(queued, hasLength(1));
    expect(queued.single.action, 'create');
    final payload = jsonDecode(queued.single.payloadJson!) as Map;
    expect(payload['profileId'], 'fiona');
    expect(payload['currentEpisode'], 3);
    expect(payload.containsKey('baseVersions'), isFalse);

    // It stops trying the server.
    final requestsBefore = requests;
    await orchestrator.synchronizeNow();
    expect(requests, requestsBefore);
  });
}
