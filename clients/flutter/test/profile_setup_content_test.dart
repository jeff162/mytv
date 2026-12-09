import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/session/profile_setup_content.dart';
import 'package:mytv_flutter/src/session/session_models.dart';

void main() {
  testWidgets('fresh device setup offers local profile and server connect', (
    tester,
  ) async {
    var createTapped = false;
    var connectTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSetupContent(
            session: const SessionBootstrapResult(
              accountId: 'local',
              instanceId: '',
              mdnsName: null,
              profiles: [],
              activeProfileId: null,
            ),
            serverUrlController: TextEditingController(
              text: 'http://mytv.local:3000',
            ),
            deviceNameController: TextEditingController(text: 'Kitchen tablet'),
            discoveredServers: const [],
            discoveringServers: false,
            savingConfig: false,
            onProfileSelected: (_) {},
            onCreateProfile: () {
              createTapped = true;
            },
            onAddProfile: () {},
            onServerSelected: (_) {},
            onRefreshServers: () {},
            onConnectToServer: () {
              connectTapped = true;
            },
          ),
        ),
      ),
    );

    expect(find.text("Who's watching?"), findsOneWidget);
    expect(
      find.text(
        'Create a new profile or connect to a server to select an existing profile.',
      ),
      findsOneWidget,
    );
    expect(find.text('Device Name'), findsOneWidget);
    expect(find.text('No MyTV servers discovered yet.'), findsOneWidget);
    expect(find.text('Enter Server Address'), findsOneWidget);
    expect(find.text('Create Profile'), findsOneWidget);

    await tester.tap(find.text('Create Profile'));
    await tester.pump();
    expect(createTapped, isTrue);

    await tester.tap(find.text('Enter Server Address'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(connectTapped, isTrue);
  });

  testWidgets('server setup lists connectable profiles', (tester) async {
    String? selectedProfileId;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSetupContent(
            session: const SessionBootstrapResult(
              accountId: 'local',
              instanceId: 'server-1',
              mdnsName: 'mytv',
              serverName: 'Living Room MyTV',
              profiles: [],
              serverProfiles: [
                AppProfile(id: 'server-profile', name: 'Jamie'),
                AppProfile(
                  id: 'device-profile',
                  name: 'Jamie',
                  originKind: 'device',
                  originDeviceName: 'Phone',
                ),
              ],
              activeProfileId: null,
            ),
            serverUrlController: TextEditingController(
              text: 'http://mytv.local:3000',
            ),
            deviceNameController: TextEditingController(text: 'Kitchen tablet'),
            discoveredServers: const [],
            discoveringServers: false,
            savingConfig: false,
            onProfileSelected: (profileId) {
              selectedProfileId = profileId;
            },
            onCreateProfile: () {},
            onAddProfile: () {},
            onServerSelected: (_) {},
            onRefreshServers: () {},
            onConnectToServer: () {},
          ),
        ),
      ),
    );

    expect(find.text('Living Room MyTV'), findsOneWidget);
    expect(
      find.text(
        'Choose an existing profile from Living Room MyTV or create a new profile.',
      ),
      findsOneWidget,
    );
    expect(find.text('Profile list from Living Room MyTV'), findsOneWidget);
    expect(find.text('Jamie - Server'), findsOneWidget);
    expect(find.text('Jamie - Phone'), findsOneWidget);
    expect(find.text('Create Profile'), findsOneWidget);

    await tester.tap(find.text('Jamie - Phone'));
    await tester.pump();

    expect(selectedProfileId, 'device-profile');
  });

  testWidgets('connected server setup explains when no profiles exist', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSetupContent(
            session: const SessionBootstrapResult(
              accountId: 'local',
              instanceId: 'server-1',
              mdnsName: 'mytv',
              serverName: 'Living Room MyTV',
              profiles: [],
              activeProfileId: null,
            ),
            serverUrlController: TextEditingController(
              text: 'http://mytv.local:3000',
            ),
            deviceNameController: TextEditingController(text: 'Kitchen tablet'),
            discoveredServers: const [],
            discoveringServers: false,
            savingConfig: false,
            onProfileSelected: (_) {},
            onCreateProfile: () {},
            onAddProfile: () {},
            onServerSelected: (_) {},
            onRefreshServers: () {},
            onConnectToServer: () {},
          ),
        ),
      ),
    );

    expect(
      find.text('No profiles are available on this server yet.'),
      findsOneWidget,
    );
    expect(find.text('Create Profile'), findsOneWidget);
  });

  testWidgets('fresh setup can choose a discovered server', (tester) async {
    DiscoveredServer? selectedServer;

    const server = DiscoveredServer(
      id: 'server-1',
      serverName: 'Living Room MyTV',
      instanceId: 'server-1',
      host: 'mytv.local',
      port: 3000,
      mdnsName: 'mytv',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSetupContent(
            session: const SessionBootstrapResult(
              accountId: 'local',
              instanceId: '',
              mdnsName: null,
              profiles: [],
              activeProfileId: null,
            ),
            serverUrlController: TextEditingController(
              text: 'http://mytv.local:3000',
            ),
            deviceNameController: TextEditingController(text: 'Kitchen tablet'),
            discoveredServers: const [server],
            discoveringServers: false,
            savingConfig: false,
            onProfileSelected: (_) {},
            onCreateProfile: () {},
            onAddProfile: () {},
            onServerSelected: (server) {
              selectedServer = server;
            },
            onRefreshServers: () {},
            onConnectToServer: () {},
          ),
        ),
      ),
    );

    expect(
      find.text('Select an existing server or enter an address manually'),
      findsOneWidget,
    );
    expect(find.text('Living Room MyTV'), findsOneWidget);
    expect(find.text('mytv.local'), findsOneWidget);

    await tester.tap(find.text('Living Room MyTV'));
    await tester.pump();

    expect(selectedServer?.id, 'server-1');
  });

  testWidgets(
    'a profile cannot be chosen or created until the device is named',
    (tester) async {
      final deviceName = TextEditingController();
      String? selectedProfileId;
      var createTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileSetupContent(
              session: const SessionBootstrapResult(
                accountId: 'local',
                instanceId: 'server-1',
                mdnsName: 'mytv',
                serverName: 'Living Room MyTV',
                profiles: [],
                serverProfiles: [AppProfile(id: 'server-profile', name: 'Pat')],
                activeProfileId: null,
              ),
              serverUrlController: TextEditingController(),
              deviceNameController: deviceName,
              discoveredServers: const [],
              discoveringServers: false,
              savingConfig: false,
              onProfileSelected: (profileId) {
                selectedProfileId = profileId;
              },
              onCreateProfile: () {
                createTapped = true;
              },
              onAddProfile: () {},
              onServerSelected: (_) {},
              onRefreshServers: () {},
              onConnectToServer: () {},
            ),
          ),
        ),
      );

      await tester.tap(find.text('Pat'));
      await tester.tap(find.text('Create Profile'));
      await tester.pump();
      expect(selectedProfileId, isNull);
      expect(createTapped, isFalse);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      await tester.tap(find.text('Create Profile'));
      await tester.pump();
      expect(createTapped, isFalse);

      await tester.enterText(find.byType(TextField), 'Den laptop');
      await tester.pump();
      await tester.tap(find.text('Pat'));
      await tester.tap(find.text('Create Profile'));
      await tester.pump();
      expect(selectedProfileId, 'server-profile');
      expect(createTapped, isTrue);
    },
  );

  testWidgets(
    "a device with profiles lists only its own, and adds through Add Profile",
    (tester) async {
      String? selectedProfileId;
      var addTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileSetupContent(
              session: const SessionBootstrapResult(
                accountId: 'local',
                instanceId: 'server-1',
                mdnsName: 'mytv',
                serverName: 'Living Room MyTV',
                profiles: [AppProfile(id: 'mine', name: 'Pat')],
                serverProfiles: [
                  AppProfile(id: 'mine', name: 'Pat'),
                  AppProfile(id: 'theirs', name: 'Robin'),
                ],
                activeProfileId: null,
              ),
              serverUrlController: TextEditingController(),
              deviceNameController: TextEditingController(text: 'Den'),
              discoveredServers: const [],
              discoveringServers: false,
              savingConfig: false,
              onProfileSelected: (profileId) {
                selectedProfileId = profileId;
              },
              onCreateProfile: () {},
              onAddProfile: () {
                addTapped = true;
              },
              onServerSelected: (_) {},
              onRefreshServers: () {},
              onConnectToServer: () {},
            ),
          ),
        ),
      );

      expect(
        find.text('Choose a profile on this device or add another.'),
        findsOneWidget,
      );
      expect(find.text('Robin'), findsNothing);
      expect(find.text('Create Profile'), findsNothing);

      await tester.tap(find.text('Pat'));
      await tester.tap(find.text('Add Profile'));
      await tester.pump();
      expect(selectedProfileId, 'mine');
      expect(addTapped, isTrue);
    },
  );
}
