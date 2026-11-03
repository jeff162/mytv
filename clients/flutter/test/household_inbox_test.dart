import 'dart:async';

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
  late Future<void> Function(String id) decline;
  late Completer<int>? acceptGate;
  late List<String> accepted;

  HouseholdInbox inbox() => HouseholdInbox(
    fetch: () async => serverRows,
    accept: (id) async {
      accepted.add(id);
      return acceptGate?.future ?? 1;
    },
    decline: (id) => decline(id),
    readSetting: (key) async => settings[key],
    writeSetting: (key, value) async => settings[key] = value,
  );

  setUp(() {
    settings = {};
    serverRows = [row('a', 100), row('b', 200)];
    decline = (_) async {};
    acceptGate = null;
    accepted = [];
  });

  // The Recs dot counts sends newer than the newest one seen, per profile,
  // and survives a restart.
  test('opening Recs marks the sends there as seen', () async {
    final first = inbox();
    await first.refresh(profileId: 'bob', available: true);
    expect(first.unseenCount, 2);
    await first.markSeen();
    expect(first.unseenCount, 0);

    serverRows = [...serverRows, row('c', 300)];
    final restarted = inbox();
    await restarted.refresh(profileId: 'bob', available: true);
    expect(restarted.unseenCount, 1);

    await restarted.refresh(profileId: 'carol', available: true);
    expect(restarted.unseenCount, 3);
  });

  test('without a server the inbox is empty', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', available: true);
    await household.refresh(profileId: 'bob', available: false);
    expect(household.items, isEmpty);
  });

  test('a failed decline puts the send back', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', available: true);
    final failing = Completer<void>();
    decline = (_) => failing.future;

    final declining = household.declineItem(household.items.first);
    expect(household.items.map((item) => item.id), ['b']);
    failing.completeError(Exception('offline'));
    await expectLater(declining, throwsException);
    expect(household.items.map((item) => item.id), ['a', 'b']);
  });

  test('a second tap while accepting sends nothing more', () async {
    final household = inbox();
    await household.refresh(profileId: 'bob', available: true);
    final item = household.items.first;
    acceptGate = Completer<int>();

    final first = household.acceptItem(item);
    expect(await household.acceptItem(item), isNull);
    expect(await household.declineItem(item), isFalse);
    acceptGate!.complete(2);
    expect(await first, 2);
    expect(accepted, ['a']);
    expect(household.items.map((item) => item.id), ['b']);
  });
}
