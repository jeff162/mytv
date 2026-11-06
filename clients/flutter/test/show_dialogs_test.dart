import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/service_picker.dart';
import 'package:mytv_flutter/src/shows/show_dialogs.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

void main() {
  testWidgets('create show dialog returns selected TMDB show details', (
    tester,
  ) async {
    CreateShowRequest? request;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showCreateShowDialog(
                    context: context,
                    searchShows: (query) async {
                      expect(query, 'better');
                      return const [
                        TmdbSearchResult(
                          tmdbId: 42,
                          title: 'Better Things',
                          year: '2016',
                          posterUrl: null,
                        ),
                      ];
                    },
                    sources: const [
                      LocalSource(
                        id: 'hulu',
                        profileId: 'profile-1',
                        name: 'Hulu',
                        type: 'streaming',
                        isActive: true,
                        updatedAt: 1782864000000,
                      ),
                    ],
                    fetchShowBundle: (tmdbId) async {
                      expect(tmdbId, 42);
                      return const TmdbShowBundle(
                        tmdbId: 42,
                        rawDetails: {
                          'name': 'Better Things',
                          'watch_providers': {
                            'flatrate': [
                              {'provider_name': 'Hulu', 'display_priority': 1},
                            ],
                          },
                        },
                        posterUrl: null,
                      );
                    },
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'better');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Better Things'), findsOneWidget);
    expect(find.text('2016'), findsOneWidget);

    await tester.tap(find.text('Better Things'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'Better Things');
    expect(request!.service, 'Hulu');
    expect(request!.status, 'watching');
    expect(request!.tmdbBundle?.tmdbId, 42);
  });

  testWidgets(
    'create show dialog marks tracked results and hides them behind See all',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return FilledButton(
                  onPressed: () {
                    showCreateShowDialog(
                      context: context,
                      sources: const [],
                      searchShows: (query) async => const [
                        TmdbSearchResult(
                          tmdbId: 1,
                          title: 'Tracked Watching',
                          year: '2020',
                          posterUrl: null,
                        ),
                        TmdbSearchResult(
                          tmdbId: 2,
                          title: 'Tracked Completed',
                          year: '2021',
                          posterUrl: null,
                        ),
                        TmdbSearchResult(
                          tmdbId: 3,
                          title: 'New One',
                          year: '2022',
                          posterUrl: null,
                        ),
                      ],
                      fetchShowBundle: (tmdbId) async =>
                          throw UnimplementedError(),
                      trackedStatusByTmdbId: const {
                        1: 'watching',
                        2: 'completed',
                      },
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Title'), 'show');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Untracked results come first; tracked ones wait behind See all.
      expect(find.text('New One'), findsOneWidget);
      expect(find.text('Tracked Watching'), findsNothing);
      await tester.tap(find.text('SEE ALL 3 RESULTS'));
      await tester.pumpAndSettle();

      expect(find.text('TRACKING'), findsOneWidget);
      expect(find.text('COMPLETED'), findsOneWidget);

      await tester.tap(find.text('Tracked Watching'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Title'))
            .controller!
            .text,
        'show',
      );
    },
  );

  test('tracked labels name each library status', () {
    expect(trackedShowLabel('watching'), 'Tracking');
    expect(trackedShowLabel('caught-up'), 'Caught Up');
    expect(trackedShowLabel('archived'), 'Archived');
    expect(trackedShowLabel('completed'), 'Completed');
  });

  testWidgets('edit show dialog returns edited fields', (tester) async {
    EditShowRequest? request;
    const show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Old Title',
      status: 'watching',
      service: 'Netflix',
      updatedAt: 1782864000000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showEditShowDialog(
                    context: context,
                    show: show,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'New Title',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Service (optional)'),
      '',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('caught up').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'New Title');
    expect(request!.service, isNull);
    expect(request!.status, 'caught-up');
  });

  testWidgets('update progress dialog marks caught up at latest episode', (
    tester,
  ) async {
    UpdateProgressRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Update Me',
      status: 'watching',
      service: 'Netflix',
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 7,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 8, 'air_date': '2024-01-01'},
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showUpdateProgressDialog(
                    context: context,
                    show: show,
                    sources: const [],
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Caught Up'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'caught-up');
    expect(request!.payloadUpdates['currentSeason'], 1);
    expect(request!.payloadUpdates['currentEpisode'], 8);
    expect(request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E8');
  });

  testWidgets(
    'update progress dialog starts caught-up shows at the newly aired season',
    (tester) async {
      UpdateProgressRequest? request;
      final show = LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'New Season Show',
        status: 'caught-up',
        service: 'Netflix',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'currentSeason': 3,
          'currentEpisode': 10,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 3,
                'episode_count': 10,
                'air_date': '2025-01-01',
              },
              {
                'season_number': 4,
                'episode_count': 1,
                'air_date': '2026-07-01',
              },
            ],
          },
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return FilledButton(
                  onPressed: () async {
                    request = await showUpdateProgressDialog(
                      context: context,
                      show: show,
                      sources: const [],
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();

      expect(request, isNotNull);
      expect(request!.status, 'watching');
      expect(request!.payloadUpdates['currentSeason'], 4);
      expect(request!.payloadUpdates['currentEpisode'], 0);
      expect(
        request!.payloadUpdates.containsKey('lastAcknowledgedEpisode'),
        isFalse,
      );
    },
  );

  testWidgets(
    'update progress dialog lets same-season new releases be marked caught up',
    (tester) async {
      UpdateProgressRequest? request;
      final show = LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Same Season Release',
        status: 'caught-up',
        service: 'Netflix',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 5,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 7,
                'air_date': '2025-01-01',
                'episodes': [
                  for (var episode = 1; episode <= 6; episode++)
                    {'episode_number': episode, 'air_date': '2026-01-01'},
                  {'episode_number': 7, 'air_date': '2099-01-01'},
                ],
              },
            ],
          },
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return FilledButton(
                  onPressed: () async {
                    request = await showUpdateProgressDialog(
                      context: context,
                      show: show,
                      sources: const [],
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<int>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ep 6').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();

      expect(request, isNotNull);
      expect(request!.status, 'caught-up');
      expect(request!.payloadUpdates['currentSeason'], 1);
      expect(request!.payloadUpdates['currentEpisode'], 6);
      expect(request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E6');
    },
  );

  testWidgets(
    'update progress dialog ignores future-dated episode rows for caught-up state',
    (tester) async {
      UpdateProgressRequest? request;
      final show = LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Future Episode Show',
        status: 'caught-up',
        service: 'Netflix',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 5,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 6,
                'air_date': '2025-01-01',
                'episodes': [
                  for (var episode = 1; episode <= 5; episode++)
                    {'episode_number': episode, 'air_date': '2026-01-01'},
                  {'episode_number': 6, 'air_date': '2099-01-01'},
                ],
              },
            ],
          },
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return FilledButton(
                  onPressed: () async {
                    request = await showUpdateProgressDialog(
                      context: context,
                      show: show,
                      sources: const [],
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();

      expect(request, isNotNull);
      expect(request!.status, 'caught-up');
      expect(request!.payloadUpdates['currentSeason'], 1);
      expect(request!.payloadUpdates['currentEpisode'], 5);
      expect(request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E5');
    },
  );

  testWidgets(
    'update progress dialog saves manual season and episode when metadata is missing',
    (tester) async {
      UpdateProgressRequest? request;
      final show = LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Manual Show',
        status: 'watching',
        service: 'Plex',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({'currentSeason': 2, 'currentEpisode': 3}),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return FilledButton(
                  onPressed: () async {
                    request = await showUpdateProgressDialog(
                      context: context,
                      show: show,
                      sources: const [],
                    );
                  },
                  child: const Text('Open'),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Season'), '4');
      await tester.enterText(
        find.widgetWithText(TextField, 'Last Episode'),
        '2',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
      await tester.pumpAndSettle();

      expect(request, isNotNull);
      expect(request!.status, 'watching');
      expect(request!.payloadUpdates['currentSeason'], 4);
      expect(request!.payloadUpdates['currentEpisode'], 2);
      expect(
        request!.payloadUpdates.containsKey('lastAcknowledgedEpisode'),
        isFalse,
      );
    },
  );

  testWidgets('update progress dialog uses metadata-backed pickers', (
    tester,
  ) async {
    UpdateProgressRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Picker Show',
      status: 'watching',
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 0,
        'tmdbData': {
          'watch_providers': {
            'flatrate': [
              {'provider_name': 'Netflix', 'display_priority': 1},
            ],
          },
          'seasons': [
            {
              'season_number': 1,
              'name': 'Season 1',
              'episode_count': 2,
              'air_date': '2025-01-01',
              'episodes': [
                {
                  'episode_number': 1,
                  'name': 'Pilot',
                  'air_date': '2025-01-01',
                },
                {
                  'episode_number': 2,
                  'name': 'Future Episode',
                  'air_date': '2099-01-01',
                },
              ],
            },
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showUpdateProgressDialog(
                    context: context,
                    show: show,
                    sources: const [
                      LocalSource(
                        id: 'hulu',
                        profileId: 'profile-1',
                        name: 'Hulu',
                        type: 'streaming',
                        isActive: true,
                        updatedAt: 1782864000000,
                      ),
                    ],
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byType(DropdownButtonFormField<int>), findsNWidgets(2));
    expect(find.byType(ServicePicker), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Season'), findsNothing);
    expect(find.widgetWithText(TextField, 'Last Episode'), findsNothing);
    expect(find.text('Suggested: Netflix'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<int>).last);
    await tester.pumpAndSettle();
    expect(find.text('Ep 1: Pilot'), findsOneWidget);
    expect(find.text('Ep 2 - 2099-01-01'), findsOneWidget);

    await tester.tap(find.text('Ep 1: Pilot').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.payloadUpdates['currentEpisode'], 1);
    expect(request!.status, 'caught-up');
    expect(request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E1');
    // The TMDB suggestion is only a hint: no service was picked.
    expect(request!.service, isNull);
  });

  testWidgets('archive dialog completes caught-up shows', (tester) async {
    ArchiveShowRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Archive Me',
      status: 'caught-up',
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 8,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 8, 'air_date': '2024-01-01'},
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: false,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Archive Show'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Archive Show'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'completed');
    expect(request!.isArchived, isTrue);
  });

  testWidgets('review dialog needs a rating before it saves', (tester) async {
    ArchiveShowRequest? request;
    var closed = false;
    final show = LocalShow(
      id: 'review-me',
      profileId: 'profile-1',
      title: 'Review Me',
      status: 'watching',
      updatedAt: 1782864000000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: true,
                  );
                  closed = true;
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Save Review'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save Review'));
    await tester.pumpAndSettle();
    expect(closed, isFalse);

    await tester.ensureVisible(find.byIcon(Icons.star_border_rounded).at(2));
    await tester.tap(find.byIcon(Icons.star_border_rounded).at(2));
    await tester.enterText(find.byType(TextField), 'Worth it.');
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Save Review'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save Review'));
    await tester.pumpAndSettle();

    expect(request?.payloadUpdates, {'rating': 3, 'comments': 'Worth it.'});
    expect(request?.status, 'watching');
    expect(request?.isArchived, isFalse);
  });

  testWidgets('archive dialog does not complete caught-up returning shows', (
    tester,
  ) async {
    ArchiveShowRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Returning Show',
      status: 'caught-up',
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'currentSeason': 3,
        'currentEpisode': 10,
        'tmdbData': {
          'status': 'Returning Series',
          'seasons': [
            {'season_number': 3, 'episode_count': 10, 'air_date': '2024-01-01'},
            {'season_number': 4, 'episode_count': 0},
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: false,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Archive Show'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Archive Show'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'archived');
    expect(request!.isArchived, isTrue);
  });

  Future<void> openReview(WidgetTester tester) async {
    final show = LocalShow(
      id: 'review-me',
      profileId: 'profile-1',
      title: 'Review Me',
      status: 'watching',
      updatedAt: 1782864000000,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showArchiveShowDialog(
                context: context,
                show: show,
                reviewOnly: true,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byIcon(Icons.star_border_rounded).at(1));
    await tester.tap(find.byIcon(Icons.star_border_rounded).at(1));
    await tester.enterText(find.byType(TextField), 'Worth it.');
    await tester.ensureVisible(find.byIcon(Icons.share_outlined));
  }

  List<MethodCall> recordCalls(WidgetTester tester, MethodChannel channel) {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    return calls;
  }

  const reviewText =
      '📺 Reviewing: Review Me\nRating: ⭐⭐\n"Worth it."\n\nShared via MyTV';

  testWidgets('review share opens the share sheet on phones', (tester) async {
    final shares = recordCalls(
      tester,
      const MethodChannel('dev.fluttercommunity.plus/share'),
    );
    final platform = recordCalls(tester, SystemChannels.platform);
    await openReview(tester);

    await tester.tap(find.byIcon(Icons.share_outlined));
    await tester.pumpAndSettle();

    expect(shares.single.arguments['text'], reviewText);
    expect(
      platform.where((call) => call.method == 'Clipboard.setData'),
      isEmpty,
    );
  });

  testWidgets('review share copies on Linux', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final shares = recordCalls(
        tester,
        const MethodChannel('dev.fluttercommunity.plus/share'),
      );
      final platform = recordCalls(tester, SystemChannels.platform);
      await openReview(tester);

      await tester.tap(find.byIcon(Icons.share_outlined));
      await tester.pump();

      expect(shares, isEmpty);
      final copy = platform.singleWhere(
        (call) => call.method == 'Clipboard.setData',
      );
      expect(copy.arguments['text'], reviewText);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
