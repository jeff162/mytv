import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/recommendations/household_inbox.dart';

void main() {
  Map<String, Object?> row(String id, int sentAt) => {
    'id': id,
    'senderName': 'Alice',
    'sentAt': sentAt,
    'shows': [
      {'id': 'show-$id', 'title': 'Show $id', 'posterUrl': null},
    ],
  };

  late Map<String, String> settings;
  late List<Map<String, Object?>> serverRows;
  late bool serverDown;
  late Future<void> Function(String id) decline;
  late Completer<HouseholdAcceptResult>? acceptGate;
  late List<String> accepted;

  const online = HouseholdInboxAccess.online;

  HouseholdInbox inbox() => HouseholdInbox(
    fetch: () async {
      if (serverDown) throw const SocketException('Connection refused');
      return serverRows;
    },
    accept: (item) async {
      if (serverDown) throw const SocketException('Connection refused');
      accepted.add(item.id);
      return acceptGate?.future ?? (imported: 1, skipped: 0);
    },
    decline: (id) => decline(id),
    readSetting: (key) async => settings[key],
    writeSetting: (key, value) async => settings[key] = value,
    isUnreachableError: (error) => error is SocketException,
  );

  List<String> ids(HouseholdInbox inbox) => [
    for (final item in inbox.items) item.id,
  ];

  setUp(() {
    settings = {};
    serverRows = [row('a', 100), row('b', 200)];
    serverDown = false;
    decline = (_) async {};
    acceptGate = null;
    accepted = [];
  });

  // The Recs dot counts sends newer than the newest one seen, per profile,
  // and survives a restart.
  test('opening Recs marks the sends there as seen', () async {
    final first = inbox();
    await first.refresh(profileId: 'bob', access: online);
    expect(first.unseenCount, 2);
    await first.markSeen();
    expect(first.unseenCount, 0);

    serverRows = [...serverRows, row('c', 300)];
    final restarted = inbox();
    await restarted.refresh(profileId: 'bob', access: online);
    expect(restarted.unseenCount, 1);

    await restarted.refresh(profileId: 'carol', access: online);
    expect(restarted.unseenCount, 3);
  });

  // Offline, the sends last loaded stay listed, after a restart too, so the
  // user knows something waits for the connection.
  test('offline shows the sends from the last load', () async {
    await inbox().refresh(profileId: 'bob', access: online);

    final restarted = inbox();
    await restarted.refresh(
      profileId: 'bob',
      access: HouseholdInboxAccess.offline,
    );
    expect(ids(restarted), ['a', 'b']);
    expect(restarted.offline, isTrue);
    expect(restarted.unseenCount, 2);

    // A load that fails falls back to the same copy.
    serverDown = true;
    final failing = inbox();
    await failing.refresh(profileId: 'bob', access: online);
    expect(ids(failing), ['a', 'b']);
    expect(failing.offline, isTrue);

    serverDown = false;
    serverRows = [row('b', 200)];
    await failing.refresh(profileId: 'bob', access: online);
    expect(ids(failing), ['b']);
    expect(failing.offline, isFalse);
  });

  // The inbox follows the app going offline and back, so Accept is never
  // offered while the banner says offline, and returns with the server.
  test('the inbox follows the app between online and offline', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', access: online);
    expect(household.needsRefresh(profileId: 'bob', access: online), isFalse);

    const offline = HouseholdInboxAccess.offline;
    expect(household.needsRefresh(profileId: 'bob', access: offline), isTrue);
    serverDown = true;
    await household.refresh(profileId: 'bob', access: offline);
    expect(household.offline, isTrue);
    expect(ids(household), ['a', 'b']);
    expect(household.needsRefresh(profileId: 'bob', access: offline), isFalse);

    serverDown = false;
    expect(household.needsRefresh(profileId: 'bob', access: online), isTrue);
    await household.refresh(profileId: 'bob', access: online);
    expect(household.offline, isFalse);

    expect(household.needsRefresh(profileId: 'carol', access: online), isTrue);
    expect(
      household.needsRefresh(
        profileId: 'bob',
        access: HouseholdInboxAccess.none,
      ),
      isTrue,
    );
  });

  test('without a server there is no inbox', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', access: online);
    await household.refresh(
      profileId: 'bob',
      access: HouseholdInboxAccess.none,
    );
    expect(household.items, isEmpty);
  });

  // The connection can drop with the page open: the accept is refused, the
  // send stays, and the page stops offering actions.
  test('an accept that cannot reach the server keeps the send', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', access: online);
    serverDown = true;

    await expectLater(
      household.acceptItem(household.items.first),
      throwsA(isA<HouseholdInboxUnreachable>()),
    );
    expect(ids(household), ['a', 'b']);
    expect(household.offline, isTrue);
  });

  test('a refused decline puts the send back', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', access: online);
    final refusal = Completer<void>();
    decline = (_) => refusal.future;

    final declining = household.declineItem(household.items.first);
    expect(ids(household), ['b']);
    refusal.completeError(Exception('already accepted'));
    await expectLater(declining, throwsException);
    expect(ids(household), ['a', 'b']);
    expect(household.offline, isFalse);
  });

  test('a second tap while accepting sends nothing more', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', access: online);
    final item = household.items.first;
    acceptGate = Completer<HouseholdAcceptResult>();

    final first = household.acceptItem(item);
    expect(await household.acceptItem(item), isNull);
    expect(await household.declineItem(item), isFalse);
    acceptGate!.complete((imported: 2, skipped: 0));
    expect(await first, (imported: 2, skipped: 0));
    expect(accepted, ['a']);
    expect(ids(household), ['b']);

    // The saved copy loses the accepted send too.
    final restarted = inbox();
    await restarted.refresh(
      profileId: 'bob',
      access: HouseholdInboxAccess.offline,
    );
    expect(ids(restarted), ['b']);
  });
}
