import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
              authorizationRequired: false,
              accountId: 'local',
              instanceId: '',
              mdnsName: null,
              profiles: [],
              activeProfileId: null,
            ),
            serverUrlController: TextEditingController(
              text: 'http://mytv.local:3000',
            ),
            useMdnsDiscovery: true,
            savingConfig: false,
            onProfileSelected: (_) {},
            onCreateProfile: () {
              createTapped = true;
            },
            onUseMdnsDiscoveryChanged: (_) {},
            onConnectToServer: () {
              connectTapped = true;
            },
          ),
        ),
      ),
    );

    expect(find.text("Who's watching?"), findsOneWidget);
    expect(find.text('Create Local Profile'), findsOneWidget);
    expect(find.text('Connect to Server'), findsOneWidget);

    await tester.tap(find.text('Create Local Profile'));
    await tester.pump();
    expect(createTapped, isTrue);

    await tester.tap(find.text('Connect to Server'));
    await tester.pump();
    expect(connectTapped, isTrue);
  });

  testWidgets('server setup lists connectable profiles', (tester) async {
    String? selectedProfileId;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSetupContent(
            session: const SessionBootstrapResult(
              authorizationRequired: false,
              accountId: 'local',
              instanceId: 'server-1',
              mdnsName: 'mytv',
              profiles: [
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
            useMdnsDiscovery: true,
            savingConfig: false,
            onProfileSelected: (profileId) {
              selectedProfileId = profileId;
            },
            onCreateProfile: () {},
            onUseMdnsDiscoveryChanged: (_) {},
            onConnectToServer: () {},
          ),
        ),
      ),
    );

    expect(find.text('Jamie - Server'), findsOneWidget);
    expect(find.text('Jamie - Phone'), findsOneWidget);
    expect(find.text('Create New Server Profile'), findsOneWidget);

    await tester.tap(find.text('Jamie - Phone'));
    await tester.pump();

    expect(selectedProfileId, 'device-profile');
  });
}
