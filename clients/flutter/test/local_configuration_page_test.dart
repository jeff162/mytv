import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/home/home_snapshot.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/settings/local_configuration_page.dart';
import 'package:mytv_flutter/src/theme/web_widgets.dart';

void main() {
  testWidgets('local configuration shows the household source mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      _pageHarness(instanceId: 'server-1', useHouseholdSources: true),
    );

    expect(find.text('Configuration'), findsOneWidget);
    await _scrollToInPage(tester, find.text('Household shared sources'));
    expect(find.text('Debug Status'), findsOneWidget);
    expect(find.text('Household shared sources'), findsOneWidget);
    expect(
      find.text(
        'Device settings are the primary runtime source. .env is only a development fallback.',
      ),
      findsNothing,
    );
  });

  testWidgets('Change Manually connects to the entered address', (
    tester,
  ) async {
    _useLargeTestView(tester);
    final urlController = TextEditingController(text: 'http://mytv.local:3000');
    String? connectedTo;

    await tester.pumpWidget(
      _pageHarness(
        serverUrlController: urlController,
        onConnectToServer: () => connectedTo = urlController.text,
      ),
    );

    expect(
      find.text('Configured server: http://mytv.local:3000'),
      findsOneWidget,
    );
    await _openManualServerDialog(tester);
    await tester.enterText(_addressField, ' http://other.local:3000 ');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    expect(connectedTo, 'http://other.local:3000');
  });

  testWidgets('cancelling Change Manually keeps the saved address', (
    tester,
  ) async {
    _useLargeTestView(tester);
    final urlController = TextEditingController(text: 'http://mytv.local:3000');
    var connected = false;

    await tester.pumpWidget(
      _pageHarness(
        serverUrlController: urlController,
        onConnectToServer: () => connected = true,
      ),
    );

    await _openManualServerDialog(tester);
    await tester.enterText(_addressField, 'http://typo.local:3000');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(connected, isFalse);
    expect(urlController.text, 'http://mytv.local:3000');
  });

  testWidgets('does not display default server as configured', (tester) async {
    await tester.pumpWidget(_pageHarness());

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
      _pageHarness(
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
      _pageHarness(
        rejectedSyncReport: const RejectedSyncReport(
          kind: 'serverRejectedPushOperations',
          count: 2,
          at: 1783598400000,
          detail:
              '2 local changes weren\'t saved because they were changed on another device first. The device now reflects the server copy.',
        ),
      ),
    );

    expect(find.text('Local changes not applied'), findsOneWidget);
    // The detail says why, once.
    expect(
      find.text(
        '2 local changes weren\'t saved because they were changed on another device first. The device now reflects the server copy.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('rejected during sync'), findsNothing);
    expect(find.textContaining('Last rejection: '), findsOneWidget);
  });

  testWidgets(
    'changes the user replaced with the server copy are not called rejected',
    (tester) async {
      _useLargeTestView(tester);

      await tester.pumpWidget(
        _pageHarness(
          rejectedSyncReport: const RejectedSyncReport(
            kind: 'reloadedFromServer',
            count: 3,
            at: 1783598400000,
          ),
        ),
      );

      expect(
        find.text('3 local changes were replaced by the server copy.'),
        findsOneWidget,
      );
      expect(find.textContaining('rejected'), findsNothing);
      expect(find.textContaining('Replaced: '), findsOneWidget);
    },
  );

  testWidgets('tmdb api key can be shown and hidden', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(_pageHarness(tmdbApiKey: 'abc123'));

    final apiKeyField = _tmdbApiKeyField;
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

  testWidgets('tmdb api key reveal enables while typing', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(_pageHarness());

    final apiKeyField = _tmdbApiKeyField;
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
      _pageHarness(
        instanceId: 'server-1',
        canProvideTmdbKey: true,
        onFetchTmdbKeyFromServer: () {
          fetchTapped = true;
        },
      ),
    );

    final apiKeyField = _tmdbApiKeyField;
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

  testWidgets('shows the per-profile source mode for a profile not sharing', (
    tester,
  ) async {
    await tester.pumpWidget(_pageHarness(instanceId: 'server-1'));

    await _scrollToInPage(tester, find.text('Server per-profile sources'));
    expect(find.text('Server per-profile sources'), findsOneWidget);
    expect(find.text('MyTV'), findsOneWidget);
  });

  testWidgets('Save Settings is enabled only while a field differs from what '
      'is stored', (tester) async {
    _useLargeTestView(tester);
    final deviceName = TextEditingController(text: 'Kitchen tablet');
    final apiKey = TextEditingController(text: 'stored-key');
    final region = TextEditingController(text: 'US');

    await tester.pumpWidget(
      _pageHarness(
        tmdbApiKey: 'stored-key',
        deviceNameController: deviceName,
        tmdbApiKeyController: apiKey,
        tmdbWatchRegionController: region,
      ),
    );
    await _scrollToInPage(tester, find.text('Save Settings'));
    expect(_saveEnabled(tester), isFalse);

    deviceName.text = 'Den tablet';
    await tester.pump();
    expect(_saveEnabled(tester), isTrue);

    // Back to the stored value: nothing to save again.
    deviceName.text = ' Kitchen tablet ';
    await tester.pump();
    expect(_saveEnabled(tester), isFalse);

    apiKey.text = 'typed-key';
    await tester.pump();
    expect(_saveEnabled(tester), isTrue);
    apiKey.text = 'stored-key';

    // Save upper-cases the region and stores an empty one as US.
    region.text = 'us';
    await tester.pump();
    expect(_saveEnabled(tester), isFalse);
    region.text = '';
    await tester.pump();
    expect(_saveEnabled(tester), isFalse);
    region.text = 'CA';
    await tester.pump();
    expect(_saveEnabled(tester), isTrue);
  });
}

bool _saveEnabled(WidgetTester tester) =>
    tester
        .widget<WideButton>(find.widgetWithText(WideButton, 'Save Settings'))
        .onPressed !=
    null;

/// The TMDB key field is the only one on the page with buttons inside it.
final _tmdbApiKeyField = find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.suffixIcon != null,
);

/// Scrolls the page until [finder] is built and visible.
Future<void> _scrollToInPage(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    // The page's own list; its text fields hold scrollables too.
    scrollable: find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first,
  );
}

void _useLargeTestView(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

final _addressField = find.descendant(
  of: find.byType(Dialog),
  matching: find.byType(TextField),
);

Future<void> _openManualServerDialog(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Change Manually'),
    120,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(find.text('Change Manually'));
  await tester.pumpAndSettle();
}

Widget _pageHarness({
  String instanceId = '',
  bool canProvideTmdbKey = false,
  bool useHouseholdSources = false,
  String serverBaseUrl = '',
  String tmdbApiKey = '',
  List<DiscoveredServer> discoveredServers = const [],
  RejectedSyncReport? rejectedSyncReport,
  ValueChanged<DiscoveredServer>? onServerSelected,
  VoidCallback? onFetchTmdbKeyFromServer,
  TextEditingController? serverUrlController,
  TextEditingController? deviceNameController,
  TextEditingController? tmdbApiKeyController,
  TextEditingController? tmdbWatchRegionController,
  VoidCallback? onConnectToServer,
}) {
  return MaterialApp(
    home: LocalConfigurationPage(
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
        tmdbApiKey: tmdbApiKey,
        tmdbWatchRegion: 'US',
        deviceName: 'Kitchen tablet',
        session: SessionBootstrapResult(
          instanceId: instanceId,
          mdnsName: null,
          canProvideTmdbKey: canProvideTmdbKey,
          profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
          activeProfileId: 'profile-1',
        ),
        useHouseholdSources: useHouseholdSources,
        searchForMatchesWhenAddingShows: true,
        rejectedSyncReport: rejectedSyncReport,
      ),
      serverUrlController:
          serverUrlController ?? TextEditingController(text: serverBaseUrl),
      deviceNameController:
          deviceNameController ?? TextEditingController(text: 'Kitchen tablet'),
      tmdbApiKeyController:
          tmdbApiKeyController ?? TextEditingController(text: tmdbApiKey),
      tmdbWatchRegionController:
          tmdbWatchRegionController ?? TextEditingController(),
      discoveredServers: discoveredServers,
      discoveringServers: false,
      savingConfig: false,
      isSyncing: false,
      onServerSelected: onServerSelected ?? (_) {},
      onRefreshServers: () {},
      onSaveConfig: () {},
      onConnectToServer: onConnectToServer ?? () {},
      onClearTmdbApiKey: () {},
      onFetchTmdbKeyFromServer: onFetchTmdbKeyFromServer ?? () {},
      onManualSync: () {},
    ),
  );
}
