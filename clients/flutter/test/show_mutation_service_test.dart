import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';
import 'package:mytv_flutter/src/shows/show_mutation_service.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ShowMutationService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = await initializeTestDatabase();
    });

    test('show progress updates include base progress version', () async {
      final suffix = DateTime.now().microsecondsSinceEpoch.toString();
      final profileId = 'profile-$suffix';
      final showId = 'show-$suffix';
      const updatedAt = 1782043200000;

      await database.upsertShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Progress Show',
          status: 'watching',
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Progress Show',
            'currentSeason': 6,
            'currentEpisode': 1,
            'progressVersion': 4,
            'updatedAt': updatedAt,
          }),
        ),
      );

      final service = ShowMutationService(
        database: database,
        tmdbService: TmdbService(database: database),
        profileIdProvider: () async => profileId,
      );

      await service.updateShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Progress Show',
          status: 'watching',
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Progress Show',
            'currentSeason': 6,
            'currentEpisode': 1,
            'progressVersion': 4,
            'updatedAt': updatedAt,
          }),
        ),
        title: 'Progress Show',
        service: null,
        status: 'watching',
        isArchived: false,
        payloadUpdates: const {'currentSeason': 6, 'currentEpisode': 2},
      );

      final queued = await database.getQueuedOperations(profileId: profileId);
      final payload =
          jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;

      expect(payload['currentSeason'], 6);
      expect(payload['currentEpisode'], 2);
      expect(payload['baseVersions'], {'progress': 4});
      // Only what changed is sent; the server assigns the new version.
      expect(payload.containsKey('title'), isFalse);
      expect(payload.containsKey('progressVersion'), isFalse);
      final stored = ShowPayloadHelper.decodeObjectMap(
        (await database.getShow(profileId: profileId, id: showId))!.rawJson,
      );
      expect(stored['progressVersion'], 5);
    });

    // An offline rating made at S1E3 after another device reached S1E5 must
    // not wind the show back: the server applies every field it is sent.
    test(
      'an edit that does not move progress sends only what changed',
      () async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const updatedAt = 1782043200000;
        final stored = LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Rated Show',
          status: 'watching',
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Rated Show',
            'status': 'watching',
            'isArchived': 0,
            'currentSeason': 1,
            'currentEpisode': 3,
            'progressVersion': 4,
            'rating': 1,
            'tmdbData': jsonEncode({'id': 1, 'name': 'Rated Show'}),
            'updatedAt': updatedAt,
          }),
        );
        await database.upsertShow(stored);
        final service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );

        await service.updateShow(
          stored,
          title: 'Rated Show',
          service: null,
          status: 'watching',
          isArchived: false,
          payloadUpdates: const {'rating': 2},
        );

        final queued = await database.getQueuedOperations(profileId: profileId);
        final payload =
            jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;
        expect(payload.keys.toSet(), {
          'id',
          'profileId',
          'updatedAt',
          'rating',
        });
        expect(payload['rating'], 2);

        // Saving with nothing changed queues nothing.
        await service.updateShow(
          stored,
          title: 'Rated Show',
          service: null,
          status: 'watching',
          isArchived: false,
          payloadUpdates: const {'rating': 2},
        );
        expect(
          await database.getQueuedOperations(profileId: profileId),
          hasLength(1),
        );
      },
    );

    test(
      'undoing a watched click builds on the current progress version',
      () async {
        // The server rejects a backwards progress move whose base version is
        // not the one it holds, so undo must be based on the version left by
        // the latest Watched click, not the pre-click copy of the show.
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const updatedAt = 1782043200000;
        final service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );

        await database.upsertShow(
          LocalShow(
            id: showId,
            profileId: profileId,
            title: 'Undo Show',
            status: 'watching',
            updatedAt: updatedAt,
            rawJson: jsonEncode({
              'id': showId,
              'profileId': profileId,
              'title': 'Undo Show',
              'currentSeason': 1,
              'currentEpisode': 1,
              'progressVersion': 4,
              'lastWatchedAt': 1780272000000,
              'updatedAt': updatedAt,
            }),
          ),
        );

        Future<LocalShow> current() async =>
            (await database.getShow(profileId: profileId, id: showId))!;

        Future<ProgressUndo?> markWatched(LocalShow show, int episode) {
          return service.updateProgress(
            show,
            service: null,
            status: 'watching',
            isArchived: false,
            payloadUpdates: {
              'currentSeason': 1,
              'currentEpisode': episode,
              'lastWatchedAt': DateTime.utc(
                2026,
                6,
                20 + episode,
              ).millisecondsSinceEpoch,
            },
          );
        }

        await markWatched(await current(), 2);
        final undo = await markWatched(await current(), 3);

        await undo!();

        final queued = await database.getQueuedOperations(profileId: profileId);
        final undoPayload =
            jsonDecode(queued.last.payloadJson!) as Map<String, dynamic>;
        expect(undoPayload['currentEpisode'], 2);
        expect(undoPayload['lastWatchedAt'], 1782086400000);
        // Two Watched clicks took the version from 4 to 6.
        expect(undoPayload['baseVersions'], {'progress': 6});

        final restored = ShowPayloadHelper.decodeObjectMap(
          (await current()).rawJson,
        );
        expect(restored['currentEpisode'], 2);
        expect(restored['progressVersion'], 7);
      },
    );

    test(
      'two quick Watched taps on the same on-screen copy advance two episodes',
      () async {
        // The second tap arrives before the list redraws, so both taps pass
        // the pre-click copy. Each must still build on the stored row, or the
        // second repeats the first and the server rejects it as stale.
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        final onScreen = LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Double Tap Show',
          status: 'watching',
          updatedAt: 1782043200000,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Double Tap Show',
            'currentSeason': 13,
            'currentEpisode': 0,
            'progressVersion': 31,
          }),
        );
        await database.upsertShow(onScreen);
        final service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );

        final taps = await Future.wait([
          service.markWatched(onScreen, watchedAt: 1782043300000),
          service.markWatched(onScreen, watchedAt: 1782043300100),
        ]);

        final queued = await database.getQueuedOperations(profileId: profileId);
        final payloads = queued
            .map((item) => jsonDecode(item.payloadJson!) as Map)
            .toList();
        expect(payloads.map((p) => p['currentEpisode']), [1, 2]);
        expect(payloads.map((p) => p['baseVersions']), [
          {'progress': 31},
          {'progress': 32},
        ]);
        // The second tap's undo restores the row from just before it.
        await taps[1]!();
        final stored = ShowPayloadHelper.decodeObjectMap(
          (await database.getShow(profileId: profileId, id: showId))!.rawJson,
        );
        expect(stored['currentEpisode'], 1);
      },
    );

    test('an edit from a stale copy keeps newer local progress', () async {
      final suffix = DateTime.now().microsecondsSinceEpoch.toString();
      final profileId = 'profile-$suffix';
      final showId = 'show-$suffix';
      final onScreen = LocalShow(
        id: showId,
        profileId: profileId,
        title: 'Stale Copy Show',
        status: 'watching',
        updatedAt: 1782043200000,
        rawJson: jsonEncode({
          'id': showId,
          'profileId': profileId,
          'title': 'Stale Copy Show',
          'currentSeason': 2,
          'currentEpisode': 4,
          'progressVersion': 7,
        }),
      );
      await database.upsertShow(onScreen);
      final service = ShowMutationService(
        database: database,
        tmdbService: TmdbService(database: database),
        profileIdProvider: () async => profileId,
      );

      await service.markWatched(onScreen, watchedAt: 1782043300000);
      await service.updateShow(
        onScreen,
        title: onScreen.title,
        service: onScreen.service,
        status: 'watching',
        isArchived: false,
        payloadUpdates: const {'lastAcknowledgedEpisode': 'S2E5'},
      );

      final stored = ShowPayloadHelper.decodeObjectMap(
        (await database.getShow(profileId: profileId, id: showId))!.rawJson,
      );
      expect(stored['currentEpisode'], 5);
      expect(stored['progressVersion'], 8);
      expect(stored['lastAcknowledgedEpisode'], 'S2E5');
    });

    test(
      'restore-style updates clear archive state and resume watching',
      () async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const updatedAt = 1782043200000;
        final show = LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Archived Show',
          status: 'completed',
          isArchived: true,
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Archived Show',
            'status': 'completed',
            'isArchived': true,
            'currentSeason': 1,
            'currentEpisode': 8,
            'updatedAt': updatedAt,
          }),
        );

        await database.upsertShow(show);

        final service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );

        await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: 'watching',
          isArchived: false,
        );

        final rows = await database.getShows(profileId: profileId);
        final restored = rows.single;
        final restoredPayload =
            jsonDecode(restored.rawJson!) as Map<String, dynamic>;
        final queued = await database.getQueuedOperations(profileId: profileId);
        final queuedPayload =
            jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;

        expect(restored.status, 'watching');
        expect(restored.isArchived, isFalse);
        expect(restoredPayload['status'], 'watching');
        expect(restoredPayload['isArchived'], isFalse);
        expect(queuedPayload['status'], 'watching');
        expect(queuedPayload['isArchived'], isFalse);
      },
    );

    group('an edit from the copy on screen', () {
      late String profileId;
      late String showId;
      late ShowMutationService service;

      // The copy the screen drew, at S2E4 with a rating of 3.
      LocalShow drawn() => LocalShow(
        id: showId,
        profileId: profileId,
        title: 'Drawn Show',
        status: 'watching',
        updatedAt: 1782043200000,
        rawJson: jsonEncode({
          'id': showId,
          'profileId': profileId,
          'title': 'Drawn Show',
          'currentSeason': 2,
          'currentEpisode': 4,
          'progressVersion': 7,
          'rating': 3,
          'comments': 'Slow start',
        }),
      );

      // The row as a pull left it while the screen still showed [drawn].
      Future<void> pulled(Map<String, Object?> changes) async {
        final row = drawn();
        await database.upsertShow(
          LocalShow(
            id: row.id,
            profileId: row.profileId,
            title: row.title,
            status: (changes['status'] as String?) ?? row.status,
            updatedAt: 1782043250000,
            rawJson: jsonEncode({
              ...ShowPayloadHelper.decodeObjectMap(row.rawJson),
              ...changes,
            }),
          ),
        );
      }

      Future<Map<String, Object?>> stored() async =>
          ShowPayloadHelper.decodeObjectMap(
            (await database.getShow(profileId: profileId, id: showId))!.rawJson,
          );

      Future<List<Map<String, Object?>>> queued() async => [
        for (final item in await database.getQueuedOperations(
          profileId: profileId,
        ))
          (jsonDecode(item.payloadJson!) as Map).cast<String, Object?>(),
      ];

      setUp(() async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        profileId = 'profile-$suffix';
        showId = 'show-$suffix';
        await database.upsertShow(drawn());
        service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );
      });

      test('keeps a pulled value of a field it left as drawn', () async {
        await pulled({'rating': 5, 'status': 'want_to_watch'});
        final show = drawn();

        // A review saves every field the dialog shows.
        await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: show.status,
          isArchived: show.isArchived,
          payloadUpdates: const {'rating': 3, 'comments': 'Got good'},
        );

        final row = await stored();
        expect(row['rating'], 5);
        expect(row['status'], 'want_to_watch');
        expect(row['comments'], 'Got good');
        final sent = (await queued()).single;
        expect(sent['comments'], 'Got good');
        expect(sent.containsKey('rating'), isFalse);
        expect(sent.containsKey('status'), isFalse);
      });

      test('moves season and episode together', () async {
        await pulled({'currentSeason': 3, 'currentEpisode': 1});

        await service.updateProgress(
          drawn(),
          service: null,
          status: 'watching',
          isArchived: false,
          payloadUpdates: const {'currentSeason': 2, 'currentEpisode': 6},
        );

        final row = await stored();
        expect((row['currentSeason'], row['currentEpisode']), (2, 6));
      });

      test('of a show deleted meanwhile is dropped', () async {
        await database.deleteEntity(table: 'shows', id: showId);
        final show = drawn();

        final written = await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: 'archived',
          isArchived: true,
        );
        final progressUndo = await service.updateProgress(
          show,
          service: null,
          status: 'watching',
          isArchived: false,
          payloadUpdates: const {'currentEpisode': 5},
        );
        final watchedUndo = await service.markWatched(show, watchedAt: 1000);

        expect(written, isNull);
        expect(progressUndo, isNull);
        expect(watchedUndo, isNull);
        expect(
          await database.getShow(profileId: profileId, id: showId),
          isNull,
        );
        expect(await queued(), isEmpty);
      });

      test('is undone from the show it wrote', () async {
        // Watch Later's undo sets the drawn status back.
        final show = drawn();
        final written = await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: 'want_to_watch',
          isArchived: false,
        );
        await service.updateShow(
          written!,
          title: show.title,
          service: show.service,
          status: show.status,
          isArchived: false,
        );
        expect((await stored())['status'], 'watching');

        // A progress undo puts back the status the move changed.
        await pulled({'status': 'want_to_watch'});
        final undo = await service.updateProgress(
          drawn(),
          service: null,
          status: 'watching',
          isArchived: false,
          payloadUpdates: const {'currentSeason': 2, 'currentEpisode': 5},
        );
        await undo!();
        final row = await stored();
        expect(row['status'], 'want_to_watch');
        expect(row['currentEpisode'], 4);
      });
    });

    group('archiving sets lastWatchedAt', () {
      Future<(LocalShow, ShowMutationService)> storeShow({
        required bool isArchived,
      }) async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final status = isArchived ? 'archived' : 'watching';
        final show = LocalShow(
          id: 'show-$suffix',
          profileId: profileId,
          title: 'Archived Show',
          status: status,
          isArchived: isArchived,
          updatedAt: 1782043200000,
          rawJson: jsonEncode({
            'id': 'show-$suffix',
            'profileId': profileId,
            'title': 'Archived Show',
            'status': status,
            'isArchived': isArchived,
            'currentSeason': 1,
            'currentEpisode': 3,
            'lastWatchedAt': 1000,
            'updatedAt': 1782043200000,
          }),
        );
        await database.upsertShow(show);
        return (
          show,
          ShowMutationService(
            database: database,
            tmdbService: TmdbService(database: database),
            profileIdProvider: () async => profileId,
          ),
        );
      }

      test('when the show becomes archived', () async {
        final (show, service) = await storeShow(isArchived: false);
        final before = DateTime.now().millisecondsSinceEpoch;

        await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: 'archived',
          isArchived: true,
        );

        final stored = ShowPayloadHelper.decodeObjectMap(
          (await database.getShows(profileId: show.profileId)).single.rawJson,
        );
        final queued = jsonDecode(
          (await database.getQueuedOperations(
            profileId: show.profileId,
          )).single.payloadJson!,
        );
        expect(stored['lastWatchedAt'], greaterThanOrEqualTo(before));
        expect(queued['lastWatchedAt'], stored['lastWatchedAt']);
      });

      test('not on a review of a show already archived', () async {
        final (show, service) = await storeShow(isArchived: true);

        await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: 'archived',
          isArchived: true,
          payloadUpdates: const {'rating': 4},
        );

        final stored = ShowPayloadHelper.decodeObjectMap(
          (await database.getShows(profileId: show.profileId)).single.rawJson,
        );
        expect(stored['lastWatchedAt'], 1000);
      });
    });

    group('episode marks', () {
      const profileId = 'marks-profile';
      const showId = 'marks-show';
      late ShowMutationService service;

      setUp(() async {
        await database.resetAllData();
        service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );
      });

      Future<LocalShow> storeShow(Map<String, Object?> fields) async {
        final show = LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Marked',
          status: 'watching',
          updatedAt: 1000,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Marked',
            'status': 'watching',
            'progressVersion': 4,
            'lastWatchedAt': 900,
            'tmdbId': 1,
            'tmdbData': {
              'seasons': [
                {
                  'season_number': 1,
                  'episode_count': 8,
                  'episodes': [
                    for (var n = 1; n <= 8; n++)
                      {
                        'id': 100 + n,
                        'episode_number': n,
                        'air_date': '2020-01-01',
                      },
                  ],
                },
              ],
            },
            ...fields,
          }),
        );
        await database.upsertShow(show);
        return (await database.getShow(profileId: profileId, id: showId))!;
      }

      Future<Map<int, EpisodeMarkState>> marks() async => {
        for (final mark in await database.getEpisodeMarks(profileId: profileId))
          mark.episodeNumber: mark.state,
      };
      Future<List<(String, Map<String, dynamic>)>> queued() async => [
        for (final item in await database.getQueuedOperations(
          profileId: profileId,
        ))
          (
            item.entityType,
            jsonDecode(item.payloadJson!) as Map<String, dynamic>,
          ),
      ];
      Future<Map<String, Object?>> stored() async =>
          ShowPayloadHelper.decodeObjectMap(
            (await database.getShow(profileId: profileId, id: showId))!.rawJson,
          );
      MarkChange change(int episode, EpisodeMarkState state) => (
        season: 1,
        episode: episode,
        state: state,
        tmdbEpisodeId: 100 + episode,
      );

      test('marks go in the show update that moves the position, and the '
          'undo puts both back', () async {
        await database.storeEpisodeMark(
          const LocalEpisodeMark(
            profileId: profileId,
            showId: showId,
            seasonNumber: 1,
            episodeNumber: 7,
            state: EpisodeMarkState.watched,
            updatedAt: 5000,
          ),
        );
        final show = await storeShow({'currentSeason': 1, 'currentEpisode': 5});
        final progress = ProgressState.of(
          ShowPayloadHelper.decodeObjectMap(show.rawJson),
        );
        final back = applyChoices(progress, [
          const EpisodeChoice(EpisodeChoiceKind.upTo, season: 1, episode: 2),
        ]);
        final undo = await service.updateProgress(
          show,
          service: null,
          status: 'watching',
          isArchived: false,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 2},
          marks: changedMarks(progress.marks, back.marks),
        );

        expect(await marks(), {7: EpisodeMarkState.cleared});
        final [(type, payload)] = await queued();
        expect(type, 'show');
        expect(payload['currentEpisode'], 2);
        expect(payload['baseVersions'], {'progress': 4});
        expect(payload['marks'], [
          {
            'seasonNumber': 1,
            'episodeNumber': 7,
            'state': 'cleared',
            'tmdbEpisodeId': null,
            // After the stored edit, whatever the clock says.
            'updatedAt': greaterThan(5000),
          },
        ]);
        expect(payload['lastWatchedAt'], greaterThan(900));

        await undo!();
        expect(await marks(), {7: EpisodeMarkState.watched});
        expect((await stored())['currentEpisode'], 5);
        expect((await stored())['lastWatchedAt'], 900);
        final undone = (await queued()).last;
        expect(undone.$1, 'show');
        expect((undone.$2['marks'] as List).single['state'], 'watched');
      });

      test('Watched on the last episode sets the specials aside, and on a '
          'special goes on through them, each with its undo', () async {
        final show = await storeShow({
          'currentSeason': 1,
          'currentEpisode': 1,
          'lastAcknowledgedEpisode': 'S1E1',
          'tmdbData': {
            'seasons': [
              {
                'season_number': 0,
                'episode_count': 2,
                'episodes': [
                  {'id': 1, 'episode_number': 1, 'air_date': '2019-06-01'},
                  {'id': 2, 'episode_number': 2, 'air_date': '2021-06-01'},
                ],
              },
              {
                'season_number': 1,
                'episode_count': 2,
                'episodes': [
                  {'id': 11, 'episode_number': 1, 'air_date': '2020-01-01'},
                  {'id': 12, 'episode_number': 2, 'air_date': '2020-01-08'},
                ],
              },
            ],
          },
        });
        final undo = await service.markWatched(show, watchedAt: 1000);
        expect((await stored())['lastAcknowledgedEpisode'], 'S0E2');
        expect(ShowPayloadHelper.isCaughtUp(await stored()), isTrue);
        await undo!();
        expect((await stored())['lastAcknowledgedEpisode'], 'S1E1');

        // A new special: Up Next is the oldest, and watching it goes on.
        final caughtUp = await storeShow({
          ...ShowPayloadHelper.decodeObjectMap(show.rawJson),
          'currentEpisode': 2,
          'lastAcknowledgedEpisode': 'S1E2',
        });
        expect(ShowPayloadHelper.nextWatchableEpisode(await stored()), (
          season: 0,
          episode: 1,
        ));
        await service.markWatched(caughtUp, watchedAt: 2000);
        expect(await marks(), {1: EpisodeMarkState.watched});
        expect((await stored())['watchingSpecials'], isTrue);
        expect((await stored())['lastAcknowledgedEpisode'], 'S0E2');
        expect(ShowPayloadHelper.nextWatchableEpisode(await stored()), (
          season: 0,
          episode: 2,
        ));
      });

      test('a skip alone is its own change, and is not a watch', () async {
        final show = await storeShow({'currentSeason': 1, 'currentEpisode': 2});
        final undo = await service.updateProgress(
          show,
          service: null,
          status: 'watching',
          isArchived: false,
          marks: [change(4, EpisodeMarkState.skipped)],
        );

        expect(await marks(), {4: EpisodeMarkState.skipped});
        final [(type, payload)] = await queued();
        expect(type, 'episode_mark');
        expect(payload['tmdbEpisodeId'], 104);
        expect((await stored())['lastWatchedAt'], 900);

        await undo!();
        expect(await marks(), {4: EpisodeMarkState.cleared});
      });

      test('Watched on an Up Next before the position marks it', () async {
        final show = await storeShow({
          'currentSeason': 1,
          'currentEpisode': 8,
          'status': 'caught-up',
        });
        await database.storeEpisodeMark(
          const LocalEpisodeMark(
            profileId: profileId,
            showId: showId,
            seasonNumber: 1,
            episodeNumber: 3,
            state: EpisodeMarkState.unwatched,
            updatedAt: 500,
          ),
        );

        final undo = await service.markWatched(show, watchedAt: 7000);

        expect(await marks(), {3: EpisodeMarkState.watched});
        final [(type, payload)] = await queued();
        expect(type, 'show');
        expect(payload.containsKey('currentEpisode'), isFalse);
        expect(payload['lastWatchedAt'], 7000);
        expect(
          (payload['marks'] as List).single,
          containsPair('tmdbEpisodeId', 103),
        );
        expect(ShowPayloadHelper.nextWatchableEpisode(await stored()), isNull);

        await undo!();
        expect(await marks(), {3: EpisodeMarkState.unwatched});
        expect((await stored())['lastWatchedAt'], 900);
      });
    });

    test('a match keeps what the user recorded, and its undo leaves a later '
        'edit', () async {
      const profileId = 'profile-match';
      const typed = LocalShow(
        id: 'show-match',
        profileId: profileId,
        title: 'fjord',
        status: 'watching',
        updatedAt: 1782043200000,
        rawJson:
            '{"mediaType":"tv","status":"watching",'
            '"currentSeason":1,"currentEpisode":2,'
            '"comments":"With Pat"}',
      );
      await database.upsertShow(typed);
      final service = ShowMutationService(
        database: database,
        tmdbService: TmdbService(database: database),
        profileIdProvider: () async => profileId,
      );
      Future<(LocalShow, Map<String, Object?>)> stored() async {
        final show = (await database.getShow(
          profileId: profileId,
          id: typed.id,
        ))!;
        return (show, ShowPayloadHelper.decodeObjectMap(show.rawJson));
      }

      final undo = await service.matchTitle(
        typed,
        const TmdbShowBundle(
          tmdbId: 990101,
          rawDetails: {
            'id': 990101,
            'name': 'Fjord Line',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 4,
                'air_date': '2020-01-01',
              },
            ],
          },
          posterUrl: 'https://image.tmdb.org/t/p/w500/fjord.jpg',
        ),
        service: 'Hulu',
      );

      final (matched, payload) = await stored();
      expect(matched.title, 'Fjord Line');
      expect(matched.service, 'Hulu');
      expect(matched.status, 'watching');
      expect(payload['tmdbId'], 990101);
      expect(payload['currentEpisode'], 2);
      expect(payload['comments'], 'With Pat');
      final sent = ShowPayloadHelper.decodeObjectMap(
        (await database.getQueuedOperations(
          profileId: profileId,
        )).single.payloadJson,
      )..remove('updatedAt');
      expect(sent, {
        'id': typed.id,
        'profileId': profileId,
        'title': 'Fjord Line',
        'service': 'Hulu',
        'tmdbId': 990101,
        'lastAcknowledgedEpisode': 'S1E4',
      });

      await service.updateShow(
        matched,
        title: matched.title,
        service: matched.service,
        status: matched.status,
        isArchived: false,
        payloadUpdates: const {'rating': 2},
      );
      await undo!();
      final (undone, left) = await stored();
      expect(undone.title, 'fjord');
      expect(undone.service, isNull);
      expect(left['tmdbId'], isNull);
      expect(left['tmdbData'], isNull);
      expect(left['lastAcknowledgedEpisode'], isNull);
      expect(left['rating'], 2);
    });
  });
}
