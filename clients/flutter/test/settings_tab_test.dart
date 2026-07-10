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

  testWidgets('settings tab shows app settings and utility entry points', (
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

    expect(find.text('APP SETTINGS'), findsOneWidget);
    expect(find.text('Search for Matches When Adding Shows'), findsOneWidget);
    expect(find.text('Household Sources'), findsOneWidget);
    expect(find.text('UTILITIES'), findsOneWidget);
    expect(find.text('Local Configuration'), findsOneWidget);
    expect(find.text('Manage Sources'), findsOneWidget);
    expect(find.text('Manage Data'), findsOneWidget);
    expect(find.text('About'), findsOneWidget);
  });

  testWidgets('about dialog follows MyTV legal layout', (tester) async {
    _useLargeTestView(tester);

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
      ),
    );

    await tester.scrollUntilVisible(
      find.text('About'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();

    expect(find.text('MyTV Tracker'), findsOneWidget);
    expect(find.text('Flutter version'), findsOneWidget);
    expect(find.text('v0.6.0'), findsOneWidget);
    expect(find.textContaining('PolyForm Noncommercial 1.0.0'), findsOneWidget);
    expect(find.text('View licenses'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets('local configuration shows household source mode from server', (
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

    await _openLocalConfiguration(tester);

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

  testWidgets('local configuration opens manual server editor', (tester) async {
    _useLargeTestView(tester);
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

    await _openLocalConfiguration(tester);

    expect(
      find.text('Configured server: http://mytv.local:3000'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('Change Manually'),
      120,
      scrollable: find.byType(Scrollable).last,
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

    await _openLocalConfiguration(tester);

    expect(find.text('No server configured'), findsOneWidget);
    expect(
      find.text('Configured server: http://mytv.local:3000'),
      findsNothing,
    );
  });

  testWidgets('local configuration lists discovered servers', (tester) async {
    _useLargeTestView(tester);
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

    await _openLocalConfiguration(tester);

    expect(find.text('Discovered MyTV servers'), findsOneWidget);
    expect(find.text('Living Room MyTV'), findsOneWidget);
    expect(find.text('mytv.local'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Living Room MyTV'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Living Room MyTV'));
    await tester.pump();

    expect(selected?.id, 'server-1');
  });

  testWidgets('local configuration reports rejected sync operations', (
    tester,
  ) async {
    _useLargeTestView(tester);

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        rejectedSyncReport: const RejectedSyncReport(
          kind: 'inactiveDevicePushRejected',
          count: 2,
          reason: 'device inactive; snapshot required',
          at: '2026-07-09T12:00:00.000Z',
          detail: 'The server marked this device inactive.',
        ),
      ),
    );

    await _openLocalConfiguration(tester);

    expect(find.text('Local changes not applied'), findsOneWidget);
    expect(
      find.text(
        '2 local changes were rejected during sync. The local database was refreshed from the server.',
      ),
      findsOneWidget,
    );
    expect(find.text('device inactive; snapshot required'), findsOneWidget);
    expect(
      find.text('The server marked this device inactive.'),
      findsOneWidget,
    );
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

    await _openLocalConfiguration(tester);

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

    await _openLocalConfiguration(tester);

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
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.visibility))
          .onPressed,
      isNull,
    );
    await tester.enterText(apiKeyField, 'new-key');
    await tester.pump();

    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.visibility))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('Show TMDB API key'));
    await tester.pump();

    expect(tester.widget<TextField>(apiKeyField).obscureText, isFalse);
  });

  testWidgets('local configuration can fetch tmdb key from server', (
    tester,
  ) async {
    _useLargeTestView(tester);
    var fetchTapped = false;

    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        canProvideTmdbKey: true,
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        onFetchTmdbKeyFromServer: () {
          fetchTapped = true;
        },
      ),
    );

    await _openLocalConfiguration(tester);

    final apiKeyField = find.widgetWithText(
      TextField,
      'TMDB API Key (optional)',
    );
    await tester.scrollUntilVisible(
      apiKeyField,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.byTooltip('Fetch TMDB key from server'), findsOneWidget);
    await tester.tap(find.byTooltip('Fetch TMDB key from server'));
    await tester.pump();

    expect(fetchTapped, isTrue);
  });

  testWidgets('settings tab exposes local search and household opt-ins', (
    tester,
  ) async {
    var toggledValue = false;
    var searchValue = true;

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
        onSearchForMatchesWhenAddingShowsChanged: (value) {
          searchValue = value;
        },
      ),
    );

    await tester.tap(find.widgetWithText(SwitchListTile, 'Household Sources'));
    await tester.pump();

    expect(toggledValue, isTrue);

    await tester.tap(
      find.widgetWithText(
        SwitchListTile,
        'Search for Matches When Adding Shows',
      ),
    );
    await tester.pump();

    expect(searchValue, isFalse);

    await _openLocalConfiguration(tester);

    expect(
      find.text('Source mode: Server per-profile sources'),
      findsOneWidget,
    );
    expect(find.text('Server: MyTV'), findsOneWidget);
    expect(find.text('Use Household Sources'), findsNothing);
  });
}

Future<void> _openLocalConfiguration(WidgetTester tester) async {
  await tester.tap(find.text('Local Configuration'));
  await tester.pumpAndSettle();
}

void _useLargeTestView(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _settingsHarness({
  required List<AppProfile> profiles,
  String instanceId = '',
  bool canProvideTmdbKey = false,
  bool useHouseholdSources = false,
  bool searchForMatchesWhenAddingShows = true,
  AccountSettingsSnapshot accountSettings = AccountSettingsSnapshot.defaults,
  String serverBaseUrl = '',
  String tmdbApiKey = '',
  List<DiscoveredServer> discoveredServers = const [],
  RejectedSyncReport? rejectedSyncReport,
  ValueChanged<DiscoveredServer>? onServerSelected,
  ValueChanged<bool>? onUseHouseholdSourcesChanged,
  ValueChanged<bool>? onSearchForMatchesWhenAddingShowsChanged,
  VoidCallback? onFetchTmdbKeyFromServer,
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
            canProvideTmdbKey: canProvideTmdbKey,
            profiles: profiles,
            activeProfileId: profiles.isEmpty ? null : profiles.first.id,
            accountSettings: accountSettings,
          ),
          useHouseholdSources: useHouseholdSources,
          searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
          rejectedSyncReport: rejectedSyncReport,
        ),
        serverUrlController: TextEditingController(text: serverBaseUrl),
        deviceNameController: TextEditingController(text: 'Kitchen tablet'),
        tmdbApiKeyController: TextEditingController(text: tmdbApiKey),
        tmdbWatchRegionController: TextEditingController(),
        discoveredServers: discoveredServers,
        discoveringServers: false,
        useHouseholdSources: useHouseholdSources,
        searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
        savingConfig: false,
        isResettingDevice: false,
        isSyncing: false,
        onUseHouseholdSourcesChanged: onUseHouseholdSourcesChanged ?? (_) {},
        onSearchForMatchesWhenAddingShowsChanged:
            onSearchForMatchesWhenAddingShowsChanged ?? (_) {},
        onServerSelected: onServerSelected ?? (_) {},
        onRefreshServers: () {},
        onSaveConfig: onSaveConfig ?? () {},
        onClearTmdbApiKey: () {},
        onFetchTmdbKeyFromServer: onFetchTmdbKeyFromServer ?? () {},
        onResetDeviceData: () {},
        onManualSync: () {},
      ),
    ),
  );
}
