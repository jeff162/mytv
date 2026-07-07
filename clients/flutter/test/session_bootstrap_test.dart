import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SessionBootstrapService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = LocalDatabase.instance;
      await database.initialize();
    });

    setUp(() async {
      await database.resetAllData();
    });

    test('fresh offline device starts without a synthetic profile', () async {
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          return http.Response('server unavailable', 503);
        }),
      );

      final session = await service.bootstrap();

      expect(session.instanceId, isEmpty);
      expect(session.profiles, isEmpty);
      expect(session.activeProfileId, isNull);
      expect(await database.getSetting('session.activeProfileId'), isNull);
    });
  });
}
