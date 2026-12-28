import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/generated/app_metadata.dart';
import 'package:mytv_flutter/src/home/home_snapshot.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/settings/settings_tab.dart';
import 'package:mytv_flutter/src/sources/household_sources_service.dart';
import 'package:mytv_flutter/src/update/release_check.dart';
import 'package:mytv_flutter/src/update/web_build_update.dart';

import 'support/fake_release_server.dart';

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
      ),
    );

    expect(find.text('OPTIONS'), findsOneWidget);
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
    expect(find.text('V$myTvProductVersion'), findsOneWidget);
    expect(find.textContaining('PolyForm Noncommercial 1.0.0'), findsOneWidget);
    expect(find.text('View licenses'), findsOneWidget);
    // Not connected, so there is no server line.
    expect(find.text('MyTV'), findsNothing);

    await tester.tap(find.byTooltip('Close'));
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

  testWidgets('about turns the release check on and links to what it found', (
    tester,
  ) async {
    _useLargeTestView(tester);
    final opened = <Uri>[];
    final check = fakeReleaseCheck(
      FakeReleaseServer(known: false),
      fetchLatest: () async => '99.0.0',
    );
    addTearDown(check.dispose);
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        releaseCheck: check,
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
    expect(check.enabled, isFalse);
    expect(find.textContaining('99.0.0'), findsNothing);

    await tester.tap(find.text('Check for New Releases'));
    await tester.pumpAndSettle();
    expect(check.enabled, isTrue);
    await tester.tap(find.textContaining('99.0.0'));
    expect(opened, [myTvLatestReleaseUrl]);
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

  testWidgets('settings tab exposes search and the household join', (
    tester,
  ) async {
    final changes = <(bool, String?)>[];
    var searchValue = true;

    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        status: const HouseholdSourcesStatus(
          householdJoinedAt: null,
          ownSourceCount: 2,
          ownOnlyCount: 2,
          householdOnlyCount: 0,
          householdInUse: false,
        ),
        onHouseholdSourcesChanged: (use, leave) async {
          changes.add((use, leave));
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
    expect(find.text('Start Household Sources?'), findsOneWidget);
    expect(
      find.text(
        'Your 2 sources become the household list. Other profiles can turn '
        'on Household Sources to share it. Your own list is kept in case you '
        'turn this off.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn On'));
    await tester.pumpAndSettle();
    expect(changes, [(true, null)]);
    expect(find.text('Start Household Sources?'), findsNothing);

    await tester.tap(find.text('Search for Matches When Adding Shows'));
    await tester.pump();

    expect(searchValue, isFalse);
  });

  testWidgets('joining a list in use says the sources are added', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        status: const HouseholdSourcesStatus(
          householdJoinedAt: null,
          ownSourceCount: 2,
          ownOnlyCount: 1,
          householdOnlyCount: 3,
          householdInUse: true,
        ),
      ),
    );

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();

    expect(find.text('Join Household Sources?'), findsOneWidget);
    expect(find.text('Join'), findsOneWidget);
  });

  group('the leave confirmation', () {
    Future<void> openLeave(
      WidgetTester tester,
      HouseholdSourcesStatus status, {
      Future<bool> Function(bool use, String? leave)? onChanged,
    }) async {
      _useLargeTestView(tester);
      await tester.pumpWidget(
        _settingsHarness(
          instanceId: 'server-1',
          useHouseholdSources: true,
          profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
          status: status,
          onHouseholdSourcesChanged: onChanged,
        ),
      );
      await tester.tap(find.text('Household Sources'));
      await tester.pumpAndSettle();
      expect(find.text('Stop using Household Sources?'), findsOneWidget);
    }

    HouseholdSourcesStatus status({
      int own = 4,
      int ownOnly = 0,
      int householdOnly = 0,
      bool inUse = true,
    }) => HouseholdSourcesStatus(
      householdJoinedAt: DateTime(2026, 3, 3).millisecondsSinceEpoch,
      ownSourceCount: own,
      ownOnlyCount: ownOnly,
      householdOnlyCount: householdOnly,
      householdInUse: inUse,
    );

    final sentences = {
      'the same sources': (
        status(),
        'Your old list has the same sources as the household list.',
      ),
      'sources only on the old list': (
        status(ownOnly: 4),
        'Your old list has 4 sources missing from the household list.',
      ),
      'sources only on the household list': (
        status(householdOnly: 6),
        'Your old list is missing 6 sources compared to the household list.',
      ),
      'sources only on each': (
        status(ownOnly: 4, householdOnly: 6),
        'Your old list has 4 sources missing from the household list, and '
            'lacks 6 that it has.',
      ),
      'an empty old list': (
        status(own: 0, householdOnly: 6),
        'Your prior list of sources was empty.',
      ),
    };
    for (final MapEntry(key: name, value: (given, sentence))
        in sentences.entries) {
      testWidgets('compares the lists: $name', (tester) async {
        await openLeave(tester, given);
        expect(
          find.text('You joined Household Sources on Mar 3, 2026. $sentence'),
          findsOneWidget,
        );
      });
    }

    testWidgets('the last profile using the list is told it goes', (
      tester,
    ) async {
      await openLeave(tester, status(inUse: false));
      expect(
        find.text(
          'You joined Household Sources on Mar 3, 2026. Your old list has '
          'the same sources as the household list. No other profile uses '
          'the household list, so it will be deleted.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('offers restoring or adding the household sources, and with no '
        'old list, none', (tester) async {
      final changes = <(bool, String?)>[];
      Future<bool> record(bool use, String? leave) async {
        changes.add((use, leave));
        return true;
      }

      await openLeave(tester, status(), onChanged: record);
      await tester.tap(find.text('Add the household sources to mine'));
      await tester.pumpAndSettle();
      await openLeave(tester, status(own: 0), onChanged: record);
      await tester.tap(find.text('Start with no sources'));
      await tester.pumpAndSettle();

      expect(changes, [(false, 'copy'), (false, 'restore')]);
    });

    testWidgets('a failed change keeps it open', (tester) async {
      var attempts = 0;
      await openLeave(
        tester,
        status(),
        onChanged: (use, leave) async {
          attempts++;
          return false;
        },
      );

      await tester.tap(find.text('Restore my old sources'));
      await tester.pumpAndSettle();

      expect(attempts, 1);
      expect(find.text('Stop using Household Sources?'), findsOneWidget);
    });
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

  group('household sources cannot be switched', () {
    Future<void> expectUnavailable(
      WidgetTester tester,
      Widget harness,
      String note,
    ) async {
      await tester.pumpWidget(harness);
      expect(find.text(note), findsOneWidget);
      await tester.tap(find.text('Household Sources'));
      await tester.pumpAndSettle();
      expect(find.byType(HouseholdSourcesDialog), findsNothing);
    }

    testWidgets('for a private profile while no profile uses the list', (
      tester,
    ) async {
      await expectUnavailable(
        tester,
        _settingsHarness(
          instanceId: 'server-1',
          profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
          deviceOnlyProfileIds: const {'profile-1'},
        ),
        'Needs a profile on the server to turn it on first.',
      );
    });

    testWidgets('for a profile waiting to join the server', (tester) async {
      await expectUnavailable(
        tester,
        _settingsHarness(
          instanceId: 'server-1',
          profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
          deviceOnlyProfileIds: const {'profile-1'},
          waitingToJoinProfileIds: const {'profile-1'},
          householdSourcesInUse: true,
        ),
        'Available once this profile has joined the server.',
      );
    });

    testWidgets('offline, without the household list here', (tester) async {
      await expectUnavailable(
        tester,
        _settingsHarness(
          profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        ),
        'Needs a connection to the server.',
      );
    });
  });

  testWidgets('a private profile can join a list in use', (tester) async {
    await tester.pumpWidget(
      _settingsHarness(
        instanceId: 'server-1',
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        deviceOnlyProfileIds: const {'profile-1'},
        householdSourcesInUse: true,
      ),
    );

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();

    expect(find.byType(HouseholdSourcesDialog), findsOneWidget);
  });

  testWidgets('turning off a list that is gone asks what to do with its '
      'sources, and can wait', (tester) async {
    _useLargeTestView(tester);
    final changes = <(bool, String?)>[];
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        deviceOnlyProfileIds: const {'profile-1'},
        useHouseholdSources: true,
        householdSourcesAside: true,
        status: const HouseholdSourcesStatus(
          householdJoinedAt: 1000,
          ownSourceCount: 2,
          ownOnlyCount: 0,
          householdOnlyCount: 1,
          householdInUse: false,
        ),
        onHouseholdSourcesChanged: (use, leave) async {
          changes.add((use, leave));
          return true;
        },
      ),
    );

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();
    expect(
      find.text('Household Sources is no longer available'),
      findsOneWidget,
    );
    expect(find.textContaining('missing 1 source'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add the household sources to mine'));
    await tester.pumpAndSettle();
    expect(changes, [(false, 'copy')]);
  });

  testWidgets('offline, a device holding the household list can switch', (
    tester,
  ) async {
    await tester.pumpWidget(
      _settingsHarness(
        profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
        holdsHouseholdList: true,
      ),
    );

    await tester.tap(find.text('Household Sources'));
    await tester.pumpAndSettle();

    expect(find.byType(HouseholdSourcesDialog), findsOneWidget);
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
  String serverBaseUrl = '',
  Set<String> deviceOnlyProfileIds = const {},
  Set<String> waitingToJoinProfileIds = const {},
  bool holdsHouseholdList = false,
  bool householdSourcesInUse = false,
  bool householdSourcesAside = false,
  HouseholdSourcesStatus status = const HouseholdSourcesStatus(
    householdJoinedAt: null,
    ownSourceCount: 0,
    ownOnlyCount: 0,
    householdOnlyCount: 0,
    householdInUse: false,
  ),
  Future<bool> Function(bool use, String? leave)? onHouseholdSourcesChanged,
  ValueChanged<bool>? onSearchForMatchesWhenAddingShowsChanged,
  VoidCallback? onOpenLocalConfiguration,
  VoidCallback? onOpenManageData,
  bool refreshingShowData = false,
  VoidCallback? onRefreshShowData,
  VoidCallback? onManageSources,
  Future<void> Function(Uri url)? onOpenLink,
  WebBuildUpdate? webBuildUpdate,
  ReleaseCheck? releaseCheck,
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
            instanceId: instanceId,
            mdnsName: null,
            canProvideTmdbKey: false,
            profiles: profiles,
            activeProfileId: profiles.isEmpty ? null : profiles.first.id,
            deviceOnlyProfileIds: deviceOnlyProfileIds,
            waitingToJoinProfileIds: waitingToJoinProfileIds,
          ),
          useHouseholdSources: useHouseholdSources,
          searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
          holdsHouseholdList: holdsHouseholdList,
          householdSourcesInUse: householdSourcesInUse,
          householdSourcesAside: householdSourcesAside,
          rejectedSyncReport: null,
        ),
        useHouseholdSources: useHouseholdSources,
        searchForMatchesWhenAddingShows: searchForMatchesWhenAddingShows,
        loadHouseholdSourcesStatus: () async => status,
        onHouseholdSourcesChanged:
            onHouseholdSourcesChanged ?? (_, _) async => true,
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
        releaseCheck: releaseCheck ?? fakeReleaseCheck(FakeReleaseServer()),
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
