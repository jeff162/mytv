import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/home/home_snapshot.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/settings/settings_tab.dart';

void main() {
  testWidgets('settings no longer exposes profile management controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
      ),
    );

    expect(find.text('Profiles'), findsNothing);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(
      find.text('Offline mode: profiles are stored on this device.'),
      findsNothing,
    );
  });

  testWidgets('settings tab shows household source mode from server settings', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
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
    expect(find.text('Debug Status'), findsOneWidget);
    expect(find.text('Configuration'), findsOneWidget);
    expect(
      find.text(
        'Device settings are the primary runtime source. .env is only a development fallback.',
      ),
      findsNothing,
    );
  });

  testWidgets('settings server configuration opens manual server editor', (
    tester,
  ) async {
    var saved = false;

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        serverBaseUrl: 'http://mytv.local:3000',
        onSaveConfig: () {
          saved = true;
        },
      ),
    );

    expect(
      find.text('Configured server: http://mytv.local:3000'),
      findsOneWidget,
    );
    await tester.tap(find.text('Change Manually'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, 'Server Address'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Server Address'),
      'http://other.local:3000',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(saved, isTrue);
  });

  testWidgets('settings does not display default server as configured', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
      ),
    );

    expect(find.text('No server configured'), findsOneWidget);
    expect(
      find.text('Configured server: http://mytv.local:3000'),
      findsNothing,
    );
  });

  testWidgets('settings server configuration lists discovered servers', (
    tester,
  ) async {
    DiscoveredServer? selected;
    const server = DiscoveredServer(
      id: 'server-1',
      serverName: 'Living Room MyTV',
      instanceId: 'server-1',
      host: 'mytv.local',
      port: 3000,
      mdnsName: 'mytv',
    );

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        serverBaseUrl: 'http://mytv.local:3000',
        discoveredServers: const [server],
        onServerSelected: (server) {
          selected = server;
        },
      ),
    );

    expect(find.text('Discovered MyTV servers'), findsOneWidget);
    expect(find.text('Living Room MyTV'), findsOneWidget);
    expect(find.text('mytv.local'), findsOneWidget);

    await tester.tap(find.text('Living Room MyTV'));
    await tester.pump();

    expect(selected?.id, 'server-1');
  });

  testWidgets('settings tmdb api key can be shown and hidden', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        tmdbApiKey: 'abc123',
      ),
    );

    final apiKeyField = find.widgetWithText(
      TextField,
      'TMDB API Key (optional)',
    );
    await tester.scrollUntilVisible(
      apiKeyField,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(tester.widget<TextField>(apiKeyField).obscureText, isTrue);
    expect(find.byTooltip('Remove stored TMDB key'), findsOneWidget);

    await tester.tap(find.byTooltip('Show TMDB API key'));
    await tester.pump();

    expect(tester.widget<TextField>(apiKeyField).obscureText, isFalse);
    expect(find.byTooltip('Hide TMDB API key'), findsOneWidget);
  });

  testWidgets('settings tmdb api key reveal enables while typing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
      ),
    );

    final apiKeyField = find.widgetWithText(
      TextField,
      'TMDB API Key (optional)',
    );
    await tester.scrollUntilVisible(
      apiKeyField,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(
      tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.visibility),
      ).onPressed,
      isNull,
    );
    await tester.enterText(apiKeyField, 'new-key');
    await tester.pump();

    expect(
      tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.visibility),
      ).onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('Show TMDB API key'));
    await tester.pump();

    expect(tester.widget<TextField>(apiKeyField).obscureText, isFalse);
  });

  testWidgets('settings tab exposes household source opt-in when available', (
    tester,
  ) async {
    var toggledValue = false;

    await tester.pumpWidget(
      _settingsHarness(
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
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Use Household Sources'), findsOneWidget);
    await tester.ensureVisible(find.text('Use Household Sources'));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();

    expect(toggledValue, isTrue);
  });
}

Widget _settingsHarness({
  required List<AppProfile> profiles,
  String instanceId = '',
  bool useHouseholdSources = false,
  AccountSettingsSnapshot accountSettings = AccountSettingsSnapshot.defaults,
  String serverBaseUrl = '',
  String tmdbApiKey = '',
  List<DiscoveredServer> discoveredServers = const [],
  ValueChanged<DiscoveredServer>? onServerSelected,
  ValueChanged<bool>? onUseHouseholdSourcesChanged,
  VoidCallback? onSaveConfig,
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
          deviceName: 'Kitchen tablet',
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
        serverUrlController: TextEditingController(text: serverBaseUrl),
        deviceNameController: TextEditingController(text: 'Kitchen tablet'),
        tmdbApiKeyController: TextEditingController(text: tmdbApiKey),
        tmdbWatchRegionController: TextEditingController(),
        discoveredServers: discoveredServers,
        discoveringServers: false,
        useHouseholdSources: useHouseholdSources,
        savingConfig: false,
        isResettingDevice: false,
        isSyncing: false,
        onUseHouseholdSourcesChanged: onUseHouseholdSourcesChanged ?? (_) {},
        onServerSelected: onServerSelected ?? (_) {},
        onRefreshServers: () {},
        onSaveConfig: onSaveConfig ?? () {},
        onClearTmdbApiKey: () {},
        onResetDeviceData: () {},
        onManualSync: () {},
      ),
    ),
  );
}
