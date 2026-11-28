import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/recs_tab_content.dart';
import 'package:mytv_flutter/src/recommendations/household_inbox.dart';
import 'package:mytv_flutter/src/recommendations/recommended_by_field.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

void main() {
  LocalRecommendation rec(
    String id,
    String title, {
    int? tmdbId,
    Map<String, Object?>? tmdbData,
  }) {
    return LocalRecommendation(
      id: id,
      profileId: 'profile-1',
      title: title,
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'id': id,
        'title': title,
        'tmdbId': ?tmdbId,
        'tmdbData': ?tmdbData,
      }),
    );
  }

  LocalShow show(String title, {int? tmdbId, bool archived = false}) {
    return LocalShow(
      id: 'show-$title',
      profileId: 'profile-1',
      title: title,
      status: archived ? 'completed' : 'watching',
      isArchived: archived,
      updatedAt: 1782864000000,
      rawJson: jsonEncode({'tmdbId': ?tmdbId}),
    );
  }

  Future<
    ({List<LocalRecommendation> accepted, List<LocalRecommendation> deleted})
  >
  pump(
    WidgetTester tester, {
    required List<LocalRecommendation> recommendations,
    void Function(LocalRecommendation recommendation)? onMissingDetails,
    List<LocalShow> shows = const [],
    List<HouseholdInboxItem> householdInbox = const [],
    bool householdInboxOffline = false,
    ValueChanged<HouseholdInboxItem>? onAcceptInboxItem,
    List<LocalRecommender>? recommenders,
    List<LocalContact> contacts = const [],
  }) async {
    final accepted = <LocalRecommendation>[];
    final deleted = <LocalRecommendation>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecsTabContent(
            recommendations: recommendations,
            shows: shows,
            sources: const [],
            posterUrlForPath: (_) => null,
            recommendedBy: RecommendedByContext(
              contacts: contacts,
              // Sally recommended each one, unless the test says otherwise.
              recommenders:
                  recommenders ??
                  [
                    for (final r in recommendations)
                      LocalRecommender(
                        id: 'recommendation:${r.id}:name:sally',
                        profileId: 'profile-1',
                        parentKind: 'recommendation',
                        parentId: r.id,
                        name: 'Sally',
                        createdAt: 1,
                      ),
                  ],
              titleOf: (_) => null,
              addFriend: (_) async => null,
              linkRows: (_, _) async {},
            ),
            searchShows: (_) async => const [],
            onSaveRecommendation: (_) async => true,
            onAcceptRecommendation: (r) async {
              accepted.add(r);
              return true;
            },
            onDeleteRecommendation: deleted.add,
            onMissingDetails: onMissingDetails ?? (_) {},
            onShare: () {},
            onOpenFriendNetwork: ([_]) {},
            checkShareCode: (_) async => const SecretMismatch(),
            importShareCode: (_) async => 0,
            householdInbox: householdInbox,
            householdInboxOffline: householdInboxOffline,
            onAcceptInboxItem: onAcceptInboxItem ?? (_) {},
            onDeclineInboxItem: (_) {},
          ),
        ),
      ),
    );
    return (accepted: accepted, deleted: deleted);
  }

  // The web `RecCard` treats a recommendation as already in the library
  // when a show has the same TMDB id or the same title ignoring case, and
  // then offers no Accept.
  // A friend shows under their current name; a recommendation without
  // recommenders reads "Anonymous", as on the web.
  testWidgets('a card names who recommended it', (tester) async {
    await pump(
      tester,
      recommendations: [rec('rec-1', 'Andor'), rec('rec-2', 'Silo')],
      contacts: const [
        LocalContact(
          id: 'c-sid',
          profileId: 'profile-1',
          name: 'Sid R',
          updatedAt: 1,
        ),
      ],
      recommenders: const [
        LocalRecommender(
          id: 'recommendation:rec-1:contact:c-sid',
          profileId: 'profile-1',
          parentKind: 'recommendation',
          parentId: 'rec-1',
          contactId: 'c-sid',
          name: 'Sid',
          createdAt: 1,
        ),
        LocalRecommender(
          id: 'recommendation:rec-1:name:uncle bob',
          profileId: 'profile-1',
          parentKind: 'recommendation',
          parentId: 'rec-1',
          name: 'Uncle Bob',
          createdAt: 2,
        ),
      ],
    );
    expect(find.text('SID R, UNCLE BOB'), findsOneWidget);
    expect(find.text('ANONYMOUS'), findsOneWidget);
  });

  testWidgets('only recommendations not in the library can be accepted', (
    tester,
  ) async {
    final (:accepted, deleted: _) = await pump(
      tester,
      recommendations: [
        rec('by-id', 'Renamed Locally', tmdbId: 42),
        rec('by-title', 'the bear'),
        rec('new', 'Severance', tmdbId: 7),
      ],
      shows: [
        show('Original Title', tmdbId: 42, archived: true),
        show('The Bear'),
      ],
    );

    final acceptButtons = find.byTooltip('Accept & Watch Now');
    expect(acceptButtons, findsOneWidget);
    await tester.tap(acceptButtons);
    expect(accepted.map((r) => r.id), ['new']);
  });

  // As on the web, the Import button counts the household sends waiting,
  // and they are listed with Accept once the import panel is open.
  testWidgets('household sends wait in the import panel', (tester) async {
    final acceptedItems = <HouseholdInboxItem>[];
    await pump(
      tester,
      recommendations: const [],
      householdInbox: const [
        HouseholdInboxItem(
          id: 'send-1',
          senderName: 'Alice',
          sentAt: 1782864000000,
          shows: [
            HouseholdInboxShow(title: 'Severance', mediaType: MediaType.tv),
            HouseholdInboxShow(
              title: 'Shogun',
              mediaType: MediaType.tv,
              existing: ExistingShow.watching,
            ),
            HouseholdInboxShow(title: 'Andor', mediaType: MediaType.tv),
            HouseholdInboxShow(title: 'The Bear', mediaType: MediaType.tv),
            HouseholdInboxShow(title: 'Slow Horses', mediaType: MediaType.tv),
          ],
        ),
      ],
      onAcceptInboxItem: acceptedItems.add,
    );

    expect(find.text('1'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);

    await tester.tap(find.byTooltip('Import Recommendations'));
    await tester.pumpAndSettle();
    // A show the accept will skip says so.
    expect(
      find.text(ExistingShow.watching.label.toUpperCase()),
      findsOneWidget,
    );
    // A long send lists its first shows and opens the rest on a tap.
    expect(find.text('Slow Horses'), findsNothing);
    await tester.tap(find.textContaining('more'));
    await tester.pumpAndSettle();
    expect(find.text('Slow Horses'), findsOneWidget);

    final accept = find.text('Accept');
    await tester.ensureVisible(accept);
    await tester.tap(accept);
    expect(acceptedItems.map((item) => item.id), ['send-1']);
  });

  // Offline the sends stay listed, but can only be acted on once connected.
  testWidgets('offline sends cannot be accepted', (tester) async {
    final acceptedItems = <HouseholdInboxItem>[];
    await pump(
      tester,
      recommendations: const [],
      householdInbox: const [
        HouseholdInboxItem(
          id: 'send-1',
          senderName: 'Alice',
          sentAt: 1782864000000,
          shows: [
            HouseholdInboxShow(title: 'Severance', mediaType: MediaType.tv),
          ],
        ),
      ],
      householdInboxOffline: true,
      onAcceptInboxItem: acceptedItems.add,
    );
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byTooltip('Import Recommendations'));
    await tester.pumpAndSettle();
    final accept = find.text('Accept');
    await tester.ensureVisible(accept);
    await tester.tap(accept);
    expect(acceptedItems, isEmpty);
  });

  testWidgets('delete needs a second tap within three seconds', (tester) async {
    final (accepted: _, :deleted) = await pump(
      tester,
      recommendations: [rec('rec-1', 'Severance')],
    );
    final deleteButton = find.byTooltip('Delete recommendation');

    await tester.tap(deleteButton);
    await tester.pump();
    expect(deleted, isEmpty);

    // Walking away lets the confirmation lapse, so the next tap only arms it.
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(deleteButton);
    await tester.pump();
    expect(deleted, isEmpty);

    await tester.tap(find.byTooltip('Tap again to delete'));
    await tester.pump();
    expect(deleted.map((r) => r.id), ['rec-1']);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a second tap on Accept does not accept again', (tester) async {
    final (:accepted, deleted: _) = await pump(
      tester,
      recommendations: [rec('rec-1', 'Severance')],
    );
    final acceptButton = find.byTooltip('Accept & Watch Now');

    await tester.tap(acceptButton);
    await tester.pump();
    await tester.tap(acceptButton);
    await tester.pump();

    expect(accepted.map((r) => r.id), ['rec-1']);
  });

  // The web's grey line: year, seasons and rating, from the details stored
  // with the recommendation. One with a TMDB id and no details yet asks for
  // them; one without a TMDB id has nothing to ask for.
  testWidgets('cards show stored details and ask for missing ones', (
    tester,
  ) async {
    final asked = <String>[];
    await pump(
      tester,
      recommendations: [
        rec(
          'stored',
          'The White Lotus',
          tmdbId: 111803,
          tmdbData: {
            'first_air_date': '2021-07-11',
            'number_of_seasons': 3,
            'vote_average': 7.64,
          },
        ),
        rec('missing', 'Shogun', tmdbId: 126308),
        rec('without-id', 'Severance'),
      ],
      onMissingDetails: (r) => asked.add(r.id),
    );
    await tester.pump();

    expect(find.text('2021'), findsOneWidget);
    expect(find.text('3 Seasons'), findsOneWidget);
    expect(find.text('76%'), findsOneWidget);
    expect(asked, ['missing']);
  });
}
