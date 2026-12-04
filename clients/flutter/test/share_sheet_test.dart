import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/sent_record.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/recommendations/share_sheet.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

void main() {
  final shows = [
    for (final (id, title) in [('show-1', 'Alpha'), ('show-2', 'Beta')])
      LocalShow(
        id: id,
        profileId: 'profile-1',
        title: title,
        status: 'watching',
        updatedAt: 1782864000000,
        service: 'Netflix',
      ),
  ];

  Future<ShareCode> makeCode(List<LocalShow> picked) async {
    final bundle = ShareBundle(
      senderName: 'Zoë',
      shows: [for (final show in picked) ShareBundleShow.fromLocalShow(show)],
      timestamp: 1793577600000,
    );
    final code = await buildShareCode(senderId: 'profile-1', bundle: bundle);
    return (message: shareMessage(code), bundle: bundle);
  }

  /// What the last sheet opened by [openSheet] returned.
  late Set<String>? sheetResult;

  Future<void> openSheet(
    WidgetTester tester, {
    bool canGoBack = false,
    List<LocalShow>? showList,
    Size screen = const Size(800, 1200),
    Set<String>? selected,
    List<ShareRecipient> householdRecipients = const [],
    String? householdUnavailableMessage,
    bool canRetryHousehold = false,
    Future<HouseholdShareState> Function()? recheckHousehold,
    Future<ShareCode> Function(List<LocalShow> shows)? onCreateCode,
    Future<void> Function(List<LocalShow> shows, List<String> ids)?
    onSendHousehold,
    Future<Map<String, List<String>>> Function(
      List<LocalShow> shows,
      List<String> ids,
    )?
    checkHousehold,
    List<ShareFriend> friends = const [],
    List<SentRecord> sent = const [],
    Future<void> Function(List<LocalShow> shows, List<ShareFriend> friends)?
    onRecordSent,
  }) async {
    final listed = showList ?? shows;
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => sheetResult = await showShareSheet(
              context: context,
              shows: listed,
              selectedShowIds: selected ?? {for (final show in listed) show.id},
              sources: const [],
              posterUrlForPath: (_) => null,
              household: (
                recipients: householdRecipients,
                unavailableMessage: householdUnavailableMessage,
                canRetry: canRetryHousehold,
              ),
              recheckHousehold: recheckHousehold,
              onCreateCode:
                  onCreateCode ?? (_) async => throw UnimplementedError(),
              onSendHousehold:
                  onSendHousehold ?? (_, _) async => throw UnimplementedError(),
              checkHousehold: checkHousehold,
              friends: friends,
              sent: sent,
              onRecordSent: onRecordSent,
              canGoBack: canGoBack,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    sheetResult = null;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('Friends lists what is in the code and copies the message', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    List<LocalShow>? sharedShows;

    await openSheet(
      tester,
      onCreateCode: (picked) async {
        sharedShows = picked;
        final bundle = ShareBundle(
          senderName: 'Zoë',
          shows: [
            for (final show in picked) ShareBundleShow.fromLocalShow(show),
          ],
          timestamp: 1793577600000,
        );
        final code = await buildShareCode(
          senderId: 'profile-1',
          bundle: bundle,
        );
        return (message: shareMessage(code), bundle: bundle);
      },
    );

    // Deselect Beta, then send.
    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(sharedShows?.map((show) => show.id), ['show-1']);
    expect(find.text('BUNDLE READY'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    expect(find.textContaining('BEGIN MYTV BUNDLE'), findsNothing);

    await tester.tap(find.text('COPY FULL MESSAGE'));
    await tester.pump();
    expect(
      (readImportedBundle(copied!) as ShareCodeBundle).code['senderId'],
      'profile-1',
    );

    await tester.tap(find.text('DONE'));
    await tester.pumpAndSettle();
    expect(find.text('BUNDLE READY'), findsNothing);
  });

  testWidgets('sending does nothing with no shows selected', (tester) async {
    var called = false;
    await openSheet(
      tester,
      onCreateCode: (_) async {
        called = true;
        throw UnimplementedError();
      },
    );

    await tester.tap(find.text('Alpha'));
    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.pumpAndSettle();

    expect(called, isFalse);
  });

  // The Recs header's Share opens with every library show listed and none
  // picked, as on the web.
  testWidgets('opened with nothing picked, it sends only what is picked', (
    tester,
  ) async {
    List<LocalShow>? sharedShows;
    await openSheet(
      tester,
      selected: const {},
      onCreateCode: (picked) async {
        sharedShows = picked;
        throw const ShareSheetError('stop here');
      },
    );
    expect(find.text('SELECT TITLES (0)'), findsOneWidget);

    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.pumpAndSettle();
    expect(sharedShows, isNull);

    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.pumpAndSettle();
    expect(sharedShows?.map((show) => show.id), ['show-2']);
  });

  testWidgets('a failure is shown inside the sheet', (tester) async {
    await openSheet(
      tester,
      onCreateCode: (_) async => throw const ShareSheetError('No secret here'),
    );

    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.pumpAndSettle();

    expect(find.text('No secret here'), findsOneWidget);
    expect(find.text('BUNDLE READY'), findsNothing);
  });

  testWidgets('Household explains why it is unavailable and does not send', (
    tester,
  ) async {
    var called = false;
    await openSheet(
      tester,
      householdUnavailableMessage: 'Connect to a server first.',
      onSendHousehold: (_, _) async => called = true,
    );

    await tester.tap(find.text('Household'));
    await tester.pump();
    expect(find.text('Connect to a server first.'), findsOneWidget);
    // The tab offers no choices it could not finish: no shows, no Send, and
    // no Retry, since trying the server again would not help.
    expect(find.text('Alpha'), findsNothing);
    expect(find.textContaining('SHARE LOCALLY'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(called, isFalse);

    // Friends still works.
    await tester.tap(find.text('Friends'));
    await tester.pump();
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('Household checks the server when chosen and on Retry', (
    tester,
  ) async {
    const offline = (
      recipients: <ShareRecipient>[],
      unavailableMessage: 'Not connected.',
      canRetry: true,
    );
    final answers = [
      offline,
      (
        recipients: const [ShareRecipient(id: 'ana', label: 'Ana')],
        unavailableMessage: null,
        canRetry: false,
      ),
    ];
    var checks = 0;
    await openSheet(
      tester,
      householdUnavailableMessage: 'Not connected.',
      canRetryHousehold: true,
      recheckHousehold: () async => answers[checks++],
    );

    await tester.tap(find.text('Household'));
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(find.text('Not connected.'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(checks, 2);
    // Back online: the recipients and shows appear.
    expect(find.text('Not connected.'), findsNothing);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('Household sends to the chosen profiles and closes', (
    tester,
  ) async {
    List<String>? sentTo;
    List<LocalShow>? sentShows;
    await openSheet(
      tester,
      householdRecipients: const [
        ShareRecipient(id: 'ana', label: 'Ana'),
        ShareRecipient(id: 'ben', label: 'Ben'),
      ],
      onSendHousehold: (picked, ids) async {
        sentShows = picked;
        sentTo = ids;
      },
    );

    await tester.tap(find.text('Household'));
    await tester.pump();
    // No profile chosen yet: nothing is sent.
    await tester.tap(find.textContaining('SHARE LOCALLY'));
    await tester.pump();
    expect(sentTo, isNull);

    await tester.tap(find.text('Ben'));
    await tester.pump();
    await tester.tap(find.textContaining('SHARE LOCALLY'));
    await tester.pumpAndSettle();

    expect(sentTo, ['ben']);
    expect(sentShows?.map((show) => show.id), ['show-1', 'show-2']);
    expect(find.text('SHARE TITLES'), findsNothing);
  });

  // From Library, Back hands the picks back so more shows can be added;
  // the X cancels. Opened from Recs there is nothing to go back to.
  testWidgets('Back from the first step returns the picks', (tester) async {
    await openSheet(tester);
    expect(find.byTooltip('Back'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await openSheet(tester, canGoBack: true);
    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('SHARE TITLES'), findsNothing);
    expect(sheetResult, {'show-1'});

    await openSheet(tester, canGoBack: true);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(sheetResult, isNull);
  });

  // Picking Friends by mistake: Back from Bundle Ready returns to the
  // picker with the picks kept, so the same shows can go to the household.
  testWidgets('Back from Bundle Ready keeps the picks', (tester) async {
    List<LocalShow>? sentShows;
    List<String>? sentTo;
    await openSheet(
      tester,
      householdRecipients: const [ShareRecipient(id: 'ben', label: 'Ben')],
      onCreateCode: makeCode,
      onSendHousehold: (picked, ids) async {
        sentShows = picked;
        sentTo = ids;
      },
    );

    await tester.tap(find.text('Beta'));
    await tester.pump();
    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('BUNDLE READY'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Household'));
    await tester.pump();
    await tester.tap(find.text('Ben'));
    await tester.pump();
    await tester.tap(find.textContaining('SHARE LOCALLY'));
    await tester.pumpAndSettle();

    expect(sentShows?.map((show) => show.id), ['show-1']);
    expect(sentTo, ['ben']);
  });

  // The recipients sit above the show list, so a long list cannot push
  // them off a phone screen.
  testWidgets('household recipients stay in view with many shows', (
    tester,
  ) async {
    const screen = Size(400, 800);
    List<String>? sentTo;
    await openSheet(
      tester,
      screen: screen,
      showList: [
        for (var i = 0; i < 30; i++)
          LocalShow(
            id: 'show-$i',
            profileId: 'profile-1',
            title: 'Show $i',
            status: 'watching',
            updatedAt: 1782864000000,
          ),
      ],
      householdRecipients: const [ShareRecipient(id: 'ben', label: 'Ben')],
      onSendHousehold: (_, ids) async => sentTo = ids,
    );

    await tester.tap(find.text('Household'));
    await tester.pump();
    expect(tester.getRect(find.text('Ben')).bottom, lessThan(screen.height));
    await tester.tap(find.text('Ben'));
    await tester.pump();
    await tester.tap(find.textContaining('SHARE LOCALLY'));
    await tester.pumpAndSettle();
    expect(sentTo, ['ben']);
  });

  testWidgets('the show count stays in view as the list scrolls', (
    tester,
  ) async {
    const screen = Size(400, 800);
    await openSheet(
      tester,
      screen: screen,
      selected: const {},
      showList: [
        for (var i = 0; i < 30; i++)
          LocalShow(
            id: 'show-$i',
            profileId: 'profile-1',
            title: 'Show $i',
            status: 'watching',
            updatedAt: 1782864000000,
          ),
      ],
    );
    final label = find.text('SELECT TITLES (0)');
    final top = tester.getRect(label).top;

    await tester.scrollUntilVisible(find.text('Show 29'), 200);
    await tester.tap(find.text('Show 29'));
    await tester.pump();
    expect(find.text('Show 0').hitTestable(), findsNothing);
    expect(tester.getRect(find.text('SELECT TITLES (1)')).top, top);
  });

  // Records calls on a platform channel and answers with [reply].
  List<MethodCall> mockChannel(
    WidgetTester tester,
    MethodChannel channel, [
    Object? Function(MethodCall call)? reply,
  ]) {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return reply?.call(call);
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    return calls;
  }

  Future<void> reachBundleReady(WidgetTester tester) async {
    await openSheet(tester, onCreateCode: makeCode);
    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('BUNDLE READY'), findsOneWidget);
  }

  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

  testWidgets('Share Message opens the share sheet with the full message', (
    tester,
  ) async {
    final shares = mockChannel(
      tester,
      shareChannel,
      (_) => 'dev.fluttercommunity.plus/share/unavailable',
    );
    final platform = mockChannel(tester, SystemChannels.platform);
    await reachBundleReady(tester);

    await tester.tap(find.text('SHARE MESSAGE'));
    await tester.pumpAndSettle();

    expect(shares, hasLength(1));
    final args = shares.single.arguments as Map;
    expect(
      (readImportedBundle(args['text'] as String) as ShareCodeBundle)
          .code['senderId'],
      'profile-1',
    );
    expect(args['text'], startsWith('Zoë recommends:\n'));
    expect(args['subject'], 'TV recommendations from Zoë');
    expect(args['originWidth'], greaterThan(0));
    expect(
      platform.where((call) => call.method == 'Clipboard.setData'),
      isEmpty,
    );
    expect(find.text('COPY FULL MESSAGE'), findsOneWidget);
  });

  testWidgets('Share Message copies when the share sheet fails', (
    tester,
  ) async {
    mockChannel(
      tester,
      shareChannel,
      (_) => throw PlatformException(code: 'no-sheet'),
    );
    final platform = mockChannel(tester, SystemChannels.platform);
    await reachBundleReady(tester);

    await tester.tap(find.text('SHARE MESSAGE'));
    await tester.pumpAndSettle();

    final copies = platform.where((call) => call.method == 'Clipboard.setData');
    expect(copies, hasLength(1));
    expect(find.text('COPIED'), findsOneWidget);
  });

  testWidgets('Linux offers Copy alone', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await reachBundleReady(tester);
      expect(find.text('SHARE MESSAGE'), findsNothing);
      expect(find.text('COPY FULL MESSAGE'), findsOneWidget);
      expect(find.textContaining('Share or copy'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
  void mockClipboard(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  const friends = [
    ShareFriend(profileId: 'alice-profile', name: 'Alice'),
    ShareFriend(profileId: 'bob-profile', name: 'Bob'),
  ];

  // Tagging is optional and comes before the code. A tagged friend who
  // already got shows gets a line, and the send counts once the code is
  // copied, however many times that is.
  testWidgets(
    'Tag Friends warns about repeats and records a copied send once',
    (tester) async {
      mockClipboard(tester);
      final recorded = <String>[];
      await openSheet(
        tester,
        friends: friends,
        sent: const [
          (
            friendProfileId: 'alice-profile',
            mediaType: MediaType.tv,
            tmdbId: null,
            title: 'Alpha',
          ),
          (
            friendProfileId: 'alice-profile',
            mediaType: MediaType.tv,
            tmdbId: null,
            title: 'beta',
          ),
          (
            friendProfileId: 'bob-profile',
            mediaType: MediaType.tv,
            tmdbId: null,
            title: 'Alpha',
          ),
        ],
        onCreateCode: makeCode,
        onRecordSent: (picked, tagged) async => recorded.add(
          '${picked.map((show) => show.id).join(',')} to '
          '${tagged.map((friend) => friend.profileId).join(',')}',
        ),
      );

      await tester.tap(find.textContaining('SEND TO FRIENDS'));
      await tester.pump();
      expect(find.text('TAG FRIENDS'), findsOneWidget);
      expect(find.text('SEND WITHOUT TAGGING'), findsOneWidget);

      await tester.tap(find.text('Alice'));
      await tester.pump();
      expect(
        find.text('Alice already got all of these from you'),
        findsOneWidget,
      );
      expect(find.text('SEND ANYWAY (TAG 1)'), findsOneWidget);

      await tester.tap(find.text('Bob'));
      await tester.pump();
      expect(find.text('1 of 2 already sent to Bob'), findsOneWidget);
      await tester.tap(find.text('Alice'));
      await tester.pump();
      expect(find.text('SEND (TAG 1)'), findsOneWidget);

      await tester.tap(find.text('SEND (TAG 1)'));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(find.text('BUNDLE READY'), findsOneWidget);
      // A code that has not been copied went nowhere.
      expect(recorded, isEmpty);

      await tester.tap(find.text('COPY FULL MESSAGE'));
      await tester.pump();
      await tester.tap(find.text('COPIED'));
      await tester.pump();
      expect(recorded, ['show-1,show-2 to bob-profile']);

      // Back to tagging: Bob has now had both shows.
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      expect(
        find.text('Bob already got all of these from you'),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      expect(find.text('SHARE TITLES'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('a send with nobody tagged is not recorded', (tester) async {
    mockClipboard(tester);
    var recorded = false;
    await openSheet(
      tester,
      friends: friends,
      onCreateCode: makeCode,
      onRecordSent: (_, _) async => recorded = true,
    );

    await tester.tap(find.textContaining('SEND TO FRIENDS'));
    await tester.pump();
    await tester.tap(find.text('SEND WITHOUT TAGGING'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    await tester.tap(find.text('COPY FULL MESSAGE'));
    await tester.pump();

    expect(recorded, isFalse);
    await tester.pump(const Duration(seconds: 3));
  });

  // The marks follow the recipient pills, whichever order the user picks in.
  testWidgets('Household marks the shows picked recipients already have', (
    tester,
  ) async {
    await openSheet(
      tester,
      householdRecipients: const [
        ShareRecipient(id: 'ana', label: 'Ana'),
        ShareRecipient(id: 'ben', label: 'Ben'),
      ],
      checkHousehold: (listed, ids) async => {
        for (final id in ids) id: ['show-1'],
      },
    );
    await tester.tap(find.text('Household'));
    await tester.pumpAndSettle();
    expect(find.textContaining('this'), findsNothing);

    await tester.tap(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(find.text('Ana has this'), findsOneWidget);

    await tester.tap(find.text('Ben'));
    await tester.pumpAndSettle();
    expect(find.text('Ana and Ben have this'), findsOneWidget);

    await tester.tap(find.text('Ana'));
    await tester.tap(find.text('Ben'));
    await tester.pumpAndSettle();
    expect(find.textContaining('this'), findsNothing);
  });

  test('the household result says who got a send and who was skipped', () {
    expect(householdSendMessage(['Ana', 'Ben'], []), contains('Ana and Ben'));
    final mixed = householdSendMessage(['Ana'], ['Ben', 'Cy', 'Di']);
    expect(mixed, allOf(contains('Sent to Ana'), contains('Ben, Cy and Di')));
    expect(
      householdSendMessage([], ['Ben']),
      allOf(contains('Ben'), contains('nothing was sent')),
    );
  });

  group('Suggestions only', () {
    // Alpha is marked "Suggest to others"; Beta is not.
    final library = [
      for (final (id, title, suggest) in [
        ('show-1', 'Alpha', true),
        ('show-2', 'Beta', false),
      ])
        LocalShow(
          id: id,
          profileId: 'profile-1',
          title: title,
          status: 'watching',
          updatedAt: 1782864000000,
          service: 'Netflix',
          rawJson: '{"id":"$id","suggestToOthers":$suggest}',
        ),
    ];

    testWidgets('starts on and lists only suggested shows', (tester) async {
      await openSheet(tester, showList: library, selected: const {});
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsNothing);

      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(find.text('Beta'), findsOneWidget);
    });

    testWidgets('a picked show stays listed when it is switched back on', (
      tester,
    ) async {
      await openSheet(tester, showList: library, selected: const {});
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.tap(find.text('Beta'));
      await tester.pump();

      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(find.text('Beta'), findsOneWidget);
      expect(find.text('SELECT TITLES (1)'), findsOneWidget);

      // Unpicked, it is filtered out like any other.
      await tester.tap(find.text('Beta'));
      await tester.pump();
      expect(find.text('Beta'), findsNothing);
    });

    testWidgets('is not offered when no show is suggested', (tester) async {
      await openSheet(tester, selected: const {});
      expect(find.byType(Switch), findsNothing);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);
    });

    testWidgets('is not offered for shows already picked', (tester) async {
      await openSheet(tester, showList: library);
      expect(find.byType(Switch), findsNothing);
      expect(find.text('Beta'), findsOneWidget);
    });
  });
}
