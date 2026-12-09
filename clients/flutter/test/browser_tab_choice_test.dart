import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/home/home_snapshot_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/security/secure_settings_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';

import 'support/test_database.dart';

void main() {
  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  Future<bool> usingBrowserTab() async {
    final snapshot =
        await HomeSnapshotService(
          database: database,
          bootstrapService: SessionBootstrapService(
            database: database,
            authState: AuthState.localUnauthenticated,
          ),
          secureSettingsService: SecureSettingsService(database: database),
        ).load(
          sessionOverride: const SessionBootstrapResult(
            accountId: 'local',
            instanceId: '',
            mdnsName: '',
            profiles: [],
            activeProfileId: null,
          ),
        );
    return snapshot.usingBrowserTab;
  }

  // Use MyTV in this browser instead is asked once, so it has to outlast a
  // reload, and Clear Device Data has to forget it so the tab starts over at
  // the install checklist.
  test(
    'the browser tab choice is remembered until the device is cleared',
    () async {
      expect(await usingBrowserTab(), isFalse);

      await database.setSetting(
        key: HomeSnapshotService.usingBrowserTabKey,
        value: 'true',
      );
      expect(await usingBrowserTab(), isTrue);

      await database.resetAllData();
      expect(await usingBrowserTab(), isFalse);
    },
  );
}
