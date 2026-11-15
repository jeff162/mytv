import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/session/session_profile_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
    await database.saveClientConfig(
      const ClientAppConfig(
        serverBaseUrl: 'http://mytv.local:3000',
        useMdnsDiscovery: false,
      ),
    );
  });

  // The session still says a server is connected, as it does when the
  // server stops while the app is running.
  const staleSession = SessionBootstrapResult(
    accountId: 'local',
    instanceId: 'server-a',
    mdnsName: null,
    serverName: 'Den',
    profiles: [],
    activeProfileId: null,
  );

  SessionProfileService serviceAnswering(
    Future<http.Response> Function(http.Request request) handler,
  ) {
    return SessionProfileService(
      bootstrapServiceProvider: () => SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient(handler),
      ),
    );
  }

  test('an unreachable server creates the profile on this device', () async {
    final service = serviceAnswering(
      (request) async => throw const SocketException('Connection refused'),
    );

    final result = await service.createProfile(staleSession, name: 'Jamie');

    expect(result.serverUnreachable, isTrue);
    expect(result.profile.name, 'Jamie');
    expect(
      await SessionBootstrapService.isDeviceOnlyProfile(
        database,
        result.profile.id,
      ),
      isTrue,
    );
    expect(
      await database.getSetting('session.activeProfileId'),
      result.profile.id,
    );
  });

  test('a server that refuses the profile is an error', () async {
    final service = serviceAnswering(
      (request) async =>
          http.Response('{"error":"Profile name is required."}', 400),
    );

    await expectLater(
      service.createProfile(staleSession, name: 'Jamie'),
      throwsA(isA<SessionBootstrapException>()),
    );
    expect(await database.getSetting('session.localProfilesJson'), isNull);
  });

  test(
    'a private profile is created on this device without asking the server',
    () async {
      var requests = 0;
      final service = serviceAnswering((request) async {
        requests++;
        return http.Response('{}', 500);
      });

      final result = await service.createProfile(
        staleSession,
        name: 'Jo',
        initials: 'JX',
        color: '00695c',
        private: true,
      );

      expect(requests, 0);
      expect(result.serverUnreachable, isFalse);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(
          database,
          result.profile.id,
        ),
        isTrue,
      );
      expect([result.profile.initials, result.profile.color], ['JX', '00695c']);
    },
  );

  test(
    'editing a server profile saves it here and queues only what changed',
    () async {
      var requests = 0;
      final service = serviceAnswering((request) async {
        requests++;
        return http.Response('{}', 500);
      });
      const sid = AppProfile(
        id: 'sid',
        name: 'Sid',
        initials: 'SX',
        color: '00695c',
      );
      await database.setSetting(
        key: 'session.serverProfilesJson',
        value: jsonEncode([sid.toJson()]),
      );

      await service.saveServerProfileEdit(
        sid,
        name: 'Sidney',
        initials: 'SX',
        color: 'ef6c00',
      );

      // Works offline: nothing is asked of the server.
      expect(requests, 0);
      final cached =
          (jsonDecode(
                    (await database.getSetting('session.serverProfilesJson'))!,
                  )
                  as List)
              .cast<Map<String, Object?>>();
      expect(
        [cached.single['name'], cached.single['color']],
        ['Sidney', 'ef6c00'],
      );
      final queued = await database.getQueuedOperations(profileId: 'sid');
      expect(queued.single.entityType, 'profile');
      expect(queued.single.entityId, 'sid');
      expect(queued.single.action, 'update');
      final payload = jsonDecode(queued.single.payloadJson!) as Map;
      // The unchanged initials stay out, so they cannot undo a change made
      // to them elsewhere.
      expect(payload.keys.toSet(), {'id', 'name', 'color', 'updatedAt'});
      expect([payload['name'], payload['color']], ['Sidney', 'ef6c00']);
    },
  );

  test('an edit that changes nothing queues nothing', () async {
    final service = serviceAnswering(
      (request) async => http.Response('{}', 500),
    );
    const sid = AppProfile(id: 'sid', name: 'Sid', color: '00695c');

    await service.saveServerProfileEdit(
      sid,
      name: 'Sid',
      initials: null,
      color: '00695c',
    );

    expect(await database.getQueuedOperations(profileId: 'sid'), isEmpty);
  });
}
