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
          http.Response('{"error":"Device join password is required."}', 403),
    );

    await expectLater(
      service.createProfile(staleSession, name: 'Jamie'),
      throwsA(isA<SessionBootstrapException>()),
    );
    expect(await database.getSetting('session.localProfilesJson'), isNull);
  });
}
