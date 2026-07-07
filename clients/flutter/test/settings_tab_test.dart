import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/home/home_snapshot.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/settings/settings_tab.dart';

void main() {
  testWidgets('settings profile menu tolerates a stale active profile id', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        activeProfileId: 'missing-profile',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
      ),
    );

    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings profile menu deduplicates repeated profile ids', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        activeProfileId: 'profile-1',
        profiles: const [
          AppProfile(id: 'profile-1', name: 'Main'),
          AppProfile(id: 'profile-1', name: 'Duplicate Main'),
        ],
      ),
    );

    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings profile menu disambiguates repeated profile names', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        activeProfileId: 'profile-1',
        profiles: const [
          AppProfile(id: 'profile-1', name: 'Main'),
          AppProfile(
            id: 'profile-2',
            name: 'Main',
            originKind: 'device',
            originDeviceName: 'Kitchen tablet',
          ),
        ],
      ),
    );

    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(find.text('Main - Server'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();

    expect(find.text('Main - Kitchen tablet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('server-backed settings still allow creating a profile', (
    tester,
  ) async {
    var createTapped = false;

    await tester.pumpWidget(
      _settingsHarness(
        activeProfileId: 'profile-1',
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        onCreateLocalProfile: () {
          createTapped = true;
        },
      ),
    );

    await tester.tap(find.byIcon(Icons.person_add_alt_1));
    await tester.pump();

    expect(createTapped, isTrue);
  });

  testWidgets('settings tab shows household source mode from server settings', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        activeProfileId: 'profile-1',
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        useHouseholdSources: true,
        accountSettings: const AccountSettingsSnapshot(
          householdSources: true,
          enableAI: true,
          showRecommendations: true,
          householdAvailable: true,
        ),
      ),
    );

    expect(find.text('Source mode: Household shared sources'), findsOneWidget);
  });

  testWidgets('settings tab exposes household source opt-in when available', (
    tester,
  ) async {
    var toggledValue = false;

    await tester.pumpWidget(
      _settingsHarness(
        activeProfileId: 'profile-1',
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        accountSettings: const AccountSettingsSnapshot(
          householdSources: true,
          enableAI: true,
          showRecommendations: true,
          householdAvailable: true,
        ),
        onUseHouseholdSourcesChanged: (value) {
          toggledValue = value;
        },
      ),
    );

    expect(
      find.text('Source mode: Server per-profile sources'),
      findsOneWidget,
    );
    expect(find.text('Server: MyTV'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Use Household Sources'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Use Household Sources'), findsOneWidget);
    await tester.tap(find.text('Use Household Sources'));
    await tester.pump();

    expect(toggledValue, isTrue);
  });
}

Widget _settingsHarness({
  required String? activeProfileId,
  required List<AppProfile> profiles,
  String instanceId = '',
  bool useHouseholdSources = false,
  AccountSettingsSnapshot accountSettings = AccountSettingsSnapshot.defaults,
  VoidCallback? onCreateLocalProfile,
  ValueChanged<bool>? onUseHouseholdSourcesChanged,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SettingsTab(
        data: HomeSnapshot(
          counts: const LocalEntityCounts(
            shows: 0,
            sources: 0,
            recommendations: 0,
            contacts: 0,
            queuedOperations: 0,
          ),
          shows: const [],
          sources: const [],
          recommendations: const [],
          contacts: const [],
          config: ClientAppConfig.defaults,
          tmdbApiKey: '',
          tmdbWatchRegion: 'US',
          session: SessionBootstrapResult(
            authorizationRequired: false,
            accountId: 'local',
            instanceId: instanceId,
            mdnsName: null,
            profiles: profiles,
            activeProfileId: profiles.isEmpty ? null : profiles.first.id,
            accountSettings: accountSettings,
          ),
          useHouseholdSources: useHouseholdSources,
        ),
        activeProfileId: activeProfileId,
        serverUrlController: TextEditingController(),
        tmdbApiKeyController: TextEditingController(),
        tmdbWatchRegionController: TextEditingController(),
        useHouseholdSources: useHouseholdSources,
        savingConfig: false,
        isResettingDevice: false,
        isSyncing: false,
        onActiveProfileChanged: (_) {},
        onCreateLocalProfile: onCreateLocalProfile ?? () {},
        onRenameLocalProfile: () {},
        onDeleteLocalProfile: () {},
        onUseHouseholdSourcesChanged: onUseHouseholdSourcesChanged ?? (_) {},
        onSaveConfig: () {},
        onClearTmdbApiKey: () {},
        onResetDeviceData: () {},
        onManualSync: () {},
      ),
    ),
  );
}
