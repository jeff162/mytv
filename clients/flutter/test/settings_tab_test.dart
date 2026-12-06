import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/generated/app_metadata.dart';
import 'package:mytv_flutter/src/home/home_snapshot.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/settings/settings_tab.dart';
import 'package:mytv_flutter/src/update/web_build_update.dart';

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
    await tester.scrollUntilVisible(
      find.text('About'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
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
    expect(find.text('V0.6.0'), findsOneWidget);
    expect(find.textContaining('PolyForm Noncommercial 1.0.0'), findsOneWidget);
    expect(find.text('View licenses'), findsOneWidget);
    // Not connected, so there is no server line.
    expect(find.text('MyTV'), findsNothing);

    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
    expect(find.text('MyTV Tracker'), findsNothing);
  });

  testWidgets('about dialog names the connected server', (tester) async {
    _useLargeTestView(tester);

    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        serverBaseUrl: 'http://mytv.local:3000',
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

    expect(find.text('MyTV'), findsOneWidget);
    expect(find.text('mytv.local:3000'), findsOneWidget);
  });

  testWidgets('about dialog offers a newer build and follows it live', (
    tester,
  ) async {
    _useLargeTestView(tester);
    ServedBuild? served;
    var reloads = 0;
    final update = WebBuildUpdate(
      runningId: 'running',
      fetchServed: () async => served,
      reload: () async => reloads++,
    );
    addTearDown(update.dispose);

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        webBuildUpdate: update,
      ),
    );
    await tester.scrollUntilVisible(
      find.text('About'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('Reload to update'), findsNothing);

    // The check finishing while About is open updates the open dialog.
    served = const ServedBuild(id: 'newer', stamp: 'v9.9.9');
    await update.check();
    await tester.pumpAndSettle();
    expect(find.text('Build v9.9.9'), findsOneWidget);

    await tester.tap(find.text('Reload to update'));
    expect(reloads, 1);
  });

  testWidgets('opening about looks for a newer build itself', (tester) async {
    _useLargeTestView(tester);
    // On the server, but not yet seen: no check has run since it appeared.
    final update = WebBuildUpdate(
      runningId: 'running',
      fetchServed: () async => const ServedBuild(id: 'newer', stamp: 'v9.9.9'),
      reload: () async {},
    );
    addTearDown(update.dispose);

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        webBuildUpdate: update,
      ),
    );
    await tester.scrollUntilVisible(
      find.text('About'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();

    expect(find.text('Reload to update'), findsOneWidget);
    expect(find.text('Reload app'), findsNothing);
  });

  testWidgets(
    'about dialog reloads the web build on request and says why it failed',
    (tester) async {
      _useLargeTestView(tester);
      Object? reloadError;
      var reloads = 0;
      final update = WebBuildUpdate(
        runningId: 'running',
        fetchServed: () async => null,
        reload: () async {
          reloads++;
          if (reloadError != null) throw reloadError;
        },
      );
      addTearDown(update.dispose);

      await tester.pumpWidget(
        _settingsHarness(
          profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
          webBuildUpdate: update,
          serverBaseUrl: 'https://mytv.home.arpa:3001',
        ),
      );
      await tester.scrollUntilVisible(
        find.text('About'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('About'));
      await tester.pumpAndSettle();

      // No newer build was found, and it reloads all the same.
      reloadError = const WebBuildDownloadError.unreachable(
        'https://mytv.home.arpa:3001/main.dart.js',
      );
      await tester.tap(find.text('Reload app'));
      await tester.pumpAndSettle();
      expect(reloads, 1);
      expect(find.textContaining('mytv.home.arpa:3001'), findsWidgets);
      expect(find.textContaining('certificate'), findsOneWidget);

      // A reload that works restarts the page, so the button stays busy.
      reloadError = null;
      await tester.tap(find.text('Reload app'));
      await tester.pump();
      expect(reloads, 2);
      expect(find.textContaining('certificate'), findsNothing);
    },
  );

  testWidgets('a native build has nothing to reload', (tester) async {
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
    expect(find.text('Reload app'), findsNothing);
  });

  testWidgets('settings tab exposes local search and household opt-ins', (
    tester,
  ) async {
    bool? toggledValue;
    var searchValue = true;

    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        accountSettings: const AccountSettingsSnapshot(
          householdSources: true,
          enableAI: true,
          showRecommendations: true,
        ),
        onUseHouseholdSourcesChanged: (value) async {
          toggledValue = value;
          return true;
        },
        onSearchForMatchesWhenAddingShowsChanged: (value) {
          searchValue = value;
        },
      ),
    );

    // Household Sources asks first; Cancel changes nothing.
    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();
    expect(find.text('Switch to Household Sources?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(toggledValue, isNull);
    expect(find.text('Switch to Household Sources?'), findsNothing);

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    expect(toggledValue, isTrue);
    expect(find.text('Switch to Household Sources?'), findsNothing);

    await tester.tap(find.text('Search for Matches When Adding Shows'));
    await tester.pump();

    expect(searchValue, isFalse);
  });

  testWidgets('settings header shows the profile and refreshes on tap', (
    tester,
  ) async {
    var refreshes = 0;
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        onRefreshShowData: () => refreshes++,
      ),
    );

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Main'), findsOneWidget);

    await tester.tap(find.byTooltip('Refresh Watchlist data'));
    await tester.pump();
    expect(refreshes, 1);

    // A refresh already running ignores further taps, as on the web.
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        refreshingShowData: true,
        onRefreshShowData: () => refreshes++,
      ),
    );
    await tester.tap(find.byTooltip('Refresh Watchlist data'));
    await tester.pump();
    expect(refreshes, 1);
  });

  testWidgets('utility buttons open their pages', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        onOpenLocalConfiguration: () => opened.add('local'),
        onManageSources: () => opened.add('sources'),
        onOpenManageData: () => opened.add('data'),
      ),
    );

    await tester.tap(find.text('Local Configuration'));
    await tester.tap(find.text('Manage Sources'));
    await tester.tap(find.text('Manage Data'));
    await tester.pump();

    expect(opened, ['local', 'sources', 'data']);
  });

  testWidgets('household sources cannot be turned on without a server', (
    tester,
  ) async {
    bool? toggledValue;
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        onUseHouseholdSourcesChanged: (value) async {
          toggledValue = value;
          return true;
        },
      ),
    );

    await tester.tap(find.text('Household Sources'));
    await tester.pump();

    expect(toggledValue, isNull);
  });

  testWidgets('a failed household sources change keeps the confirmation', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        useHouseholdSources: true,
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        accountSettings: const AccountSettingsSnapshot(
          householdSources: true,
          enableAI: true,
          showRecommendations: true,
        ),
        onUseHouseholdSourcesChanged: (value) async {
          attempts++;
          expect(value, isFalse);
          return false;
        },
      ),
    );

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disable'));
    await tester.pumpAndSettle();

    expect(attempts, 1);
    expect(find.text('Switch back to device sources?'), findsOneWidget);
  });

  testWidgets('about dialog opens the GitHub and TMDB links', (tester) async {
    _useLargeTestView(tester);
    final opened = <Uri>[];

    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        onOpenLink: (url) async => opened.add(url),
      ),
    );

    await tester.scrollUntilVisible(
      find.text('About'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('View on GitHub'));
    await tester.tapOnText(find.textRange.ofSubstring('TMDB').first);
    await tester.pump();

    expect(opened, [
      Uri.parse(myTvRepoUrl),
      Uri.parse('https://www.themoviedb.org/'),
    ]);
  });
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
  bool useHouseholdSources = false,
  bool searchForMatchesWhenAddingShows = true,
  AccountSettingsSnapshot accountSettings = AccountSettingsSnapshot.defaults,
  String serverBaseUrl = '',
  Future<bool> Function(bool value)? onUseHouseholdSourcesChanged,
  ValueChanged<bool>? onSearchForMatchesWhenAddingShowsChanged,
  VoidCallback? onOpenLocalConfiguration,
  VoidCallback? onOpenManageData,
  bool refreshingShowData = false,
  VoidCallback? onRefreshShowData,
  VoidCallback? onManageSources,
  Future<void> Function(Uri url)? onOpenLink,
  WebBuildUpdate? webBuildUpdate,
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
          config: ClientAppConfig.defaults.copyWith(
            serverBaseUrl: serverBaseUrl,
          ),
          tmdbApiKey: '',
          tmdbWatchRegion: 'US',
          deviceName: 'Kitchen tablet',
          session: SessionBootstrapResult(
            accountId: 'local',
            instanceId: instanceId,
            mdnsName: null,
            canProvideTmdbKey: false,
            profiles: profiles,
            activeProfileId: profiles.isEmpty ? null : profiles.first.id,
            accountSettings: accountSettings,
          ),
          useHouseholdSources: useHouseholdSources,
          searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
          rejectedSyncReport: null,
        ),
        useHouseholdSources: useHouseholdSources,
        searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
        onUseHouseholdSourcesChanged:
            onUseHouseholdSourcesChanged ?? (_) async => true,
        onSearchForMatchesWhenAddingShowsChanged:
            onSearchForMatchesWhenAddingShowsChanged ?? (_) {},
        onOpenLocalConfiguration: onOpenLocalConfiguration ?? () {},
        onOpenManageData: onOpenManageData ?? () {},
        profileName: profiles.isEmpty ? 'User' : profiles.first.name,
        refreshingShowData: refreshingShowData,
        showRefreshSpinner: false,
        onRefreshShowData: onRefreshShowData ?? () {},
        onManageSources: onManageSources ?? () {},
        onOpenLink: onOpenLink ?? (_) async {},
        webBuildUpdate:
            webBuildUpdate ??
            WebBuildUpdate(
              runningId: '',
              fetchServed: () async => null,
              reload: () async {},
            ),
      ),
    ),
  );
}
