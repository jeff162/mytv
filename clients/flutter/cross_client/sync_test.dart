// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Shows and recommendations made in one client appear in the other after
// sync, and a joining device gets the whole profile. How these tests work is
// in support.dart.

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/device/device_identity_service.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/show_status.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

import 'support.dart';

void main() {
  final database = setUpCrossClient();
  final web = WebClient();

  Future<void> expectBoth(
    Device device,
    String profileId, {
    required ByName shows,
    required ByName recommendations,
  }) async {
    expect(await device.shows(), shows, reason: 'Flutter shows');
    expect(await web.shows(profileId), shows, reason: 'web shows');
    expect(
      await device.lastWatched(),
      await web.lastWatched(profileId),
      reason: 'when each show was last watched',
    );
    expect(
      await device.recommendations(),
      recommendations,
      reason: 'Flutter recommendations',
    );
    expect(
      await web.recommendations(profileId),
      recommendations,
      reason: 'web recommendations',
    );
  }

  group('cross-client sync', skip: skipWithoutServer, () {
    // Scenario 3a in docs/sync-scenarios.md.
    test('a device takes a profile it made local, and the server keeps only '
        'its identity for household sends', () async {
      final profileId = await web.createProfile(
        'Going local',
        madeOnDevice: 'phone-local',
      );
      await web.setHouseholdSources(profileId, false);
      await web.setSearchForMatches(profileId, false);
      await web.addShow(profileId, title: 'Andor', status: 'watching');
      await web.addSource(profileId, name: 'Disney+');
      final device = await Device.joined(
        database(),
        profileId,
        deviceId: 'phone-local',
      );

      await device.takeLocal();

      final ids = await web.profileIds();
      expect(ids.household, isNot(contains(profileId)));
      expect(ids.private, contains(profileId));
      expect((await device.shows()).keys, ['Andor']);
      expect((await device.sources()).keys, ['Disney+']);
      // As a private profile it only registers again.
      await device.sync();
      expect((await web.profileIds()).private, contains(profileId));

      // Back on the server with everything it has.
      await device.syncWithServerAgain();
      expect((await web.profileIds()).household, contains(profileId));
      expect((await web.shows(profileId)).keys, ['Andor']);
      expect((await web.sources(profileId)).keys, ['Disney+']);
      expect(await web.searchForMatches(profileId), isFalse);
    });

    // Scenario 2 in docs/sync-scenarios.md: all of it from the snapshot.
    test('the web lists a device by its name, with nothing to send', () async {
      final identity = DeviceIdentityService(database: database());
      await identity.setDeviceName('Kitchen tablet');
      final profileId = await web.createProfile('Named device');
      final device = await Device.joined(database(), profileId);
      expect(await web.deviceNames(profileId), ['Kitchen tablet']);

      await identity.setDeviceName('Den tablet');
      await device.sync();
      expect(await web.deviceNames(profileId), ['Den tablet']);
    });

    test('a device joining a profile gets what the web added', () async {
      final friendId = await web.createProfile('Joining friend');
      final profileId = await web.createProfile('Joining');
      await web.setHouseholdSources(profileId, false);
      final netflix = await web.addSource(profileId, name: 'Netflix');
      await web.addSource(
        profileId,
        name: 'Netflix Standard',
        aliasForSourceId: netflix,
      );
      await web.addSource(
        profileId,
        name: 'Cinemax',
        providedBySourceId: netflix,
      );
      final antenna = await web.addSource(
        profileId,
        name: 'Antenna',
        type: 'ota',
      );
      await web.pauseSource(profileId, antenna);
      await web.addContact(profileId, name: 'Pat', friendProfileId: friendId);
      await web.addShow(
        profileId,
        title: 'Severance',
        status: ShowStatus.watching,
        currentSeason: 2,
        currentEpisode: 3,
        extra: {'comments': 'Gripping', 'rating': 2},
      );
      await web.addShow(
        profileId,
        title: 'Arrival',
        mediaType: MediaType.movie,
        status: ShowStatus.wantToWatch,
      );
      await web.addShow(
        profileId,
        title: 'Halt and Catch Fire',
        status: ShowStatus.completed,
        currentSeason: 4,
        currentEpisode: 10,
        extra: {'isArchived': true},
      );
      await web.addRecommendation(
        profileId,
        title: 'Slow Horses',
        notes: 'Sid says start with season 2',
        service: 'Apple TV+',
      );

      final device = await Device.joined(database(), profileId);

      await expectBoth(
        device,
        profileId,
        shows: {
          'Severance': expectedShow(
            status: ShowStatus.watching,
            season: 2,
            episode: 3,
            comments: 'Gripping',
            rating: 2,
          ),
          'Arrival': expectedShow(
            status: ShowStatus.wantToWatch,
            mediaType: MediaType.movie,
          ),
          'Halt and Catch Fire': expectedShow(
            status: ShowStatus.completed,
            season: 4,
            episode: 10,
            archived: true,
          ),
        },
        recommendations: {
          'Slow Horses': expectedRecommendation(
            notes: 'Sid says start with season 2',
            service: 'Apple TV+',
          ),
        },
      );
      final sources = {
        'Netflix': expectedSource(),
        'Netflix Standard': expectedSource(aliasFor: 'Netflix'),
        'Cinemax': expectedSource(providedBy: 'Netflix'),
        'Antenna': expectedSource(type: 'ota', paused: true),
      };
      expect(await device.sources(), sources, reason: 'Flutter sources');
      expect(await web.sources(profileId), sources, reason: 'web sources');
      final contacts = {'Pat': expectedContact(friendProfileId: friendId)};
      expect(await device.contacts(), contacts, reason: 'Flutter friends');
      expect(await web.contacts(profileId), contacts, reason: 'web friends');
    });

    test('web to Flutter: each web edit arrives on the next sync', () async {
      final profileId = await web.createProfile('Web edits');
      final device = await Device.joined(database(), profileId);
      final shows = <String, Map<String, Object?>>{};
      final recommendations = <String, Map<String, Object?>>{};
      Future<void> syncAndCheck() async {
        await device.sync();
        await expectBoth(
          device,
          profileId,
          shows: shows,
          recommendations: recommendations,
        );
      }

      final showId = await web.addShow(
        profileId,
        title: 'Severance',
        status: ShowStatus.watching,
      );
      final movieId = await web.addShow(
        profileId,
        title: 'Arrival',
        mediaType: MediaType.movie,
        status: ShowStatus.wantToWatch,
      );
      shows['Severance'] = expectedShow(status: ShowStatus.watching);
      shows['Arrival'] = expectedShow(
        status: ShowStatus.wantToWatch,
        mediaType: MediaType.movie,
      );
      await syncAndCheck();

      await web.updateShow(profileId, showId, {
        'currentSeason': 1,
        'currentEpisode': 1,
      }, progress: true);
      shows['Severance']!['currentEpisode'] = 1;
      await syncAndCheck();

      // What Update Progress writes besides the position.
      final markedAt = DateTime.now().millisecondsSinceEpoch;
      await web.updateShow(profileId, showId, {
        'service': 'Apple TV+',
        'lastAcknowledgedEpisode': 'S1E2',
        'watchingSpecials': 1,
        'marks': [
          {
            'seasonNumber': 0,
            'episodeNumber': 1,
            'state': 'watched',
            'updatedAt': markedAt,
          },
          {
            'seasonNumber': 1,
            'episodeNumber': 3,
            'state': 'skipped',
            'updatedAt': markedAt,
          },
        ],
      }, progress: true);
      shows['Severance']!
        ..['service'] = 'Apple TV+'
        ..['lastAcknowledgedEpisode'] = 'S1E2'
        ..['watchingSpecials'] = true
        ..['marks'] = ['S0E1 watched', 'S1E3 skipped'];
      await syncAndCheck();

      await web.updateShow(profileId, showId, {
        'comments': 'Watch with Pat',
        'rating': 3,
      });
      shows['Severance']!['comments'] = 'Watch with Pat';
      shows['Severance']!['rating'] = 3;
      await syncAndCheck();

      await web.updateShow(profileId, showId, {'isArchived': 1});
      shows['Severance']!['isArchived'] = true;
      await syncAndCheck();

      await web.deleteShow(profileId, movieId);
      shows.remove('Arrival');
      await syncAndCheck();

      final keptId = await web.addRecommendation(
        profileId,
        title: 'Slow Horses',
        notes: 'From Sid',
        service: 'Apple TV+',
      );
      final acceptedId = await web.addRecommendation(
        profileId,
        title: 'Past Lives',
        notes: 'Bring tissues',
        mediaType: MediaType.movie,
      );
      recommendations['Slow Horses'] = expectedRecommendation(
        notes: 'From Sid',
        service: 'Apple TV+',
      );
      recommendations['Past Lives'] = expectedRecommendation(
        notes: 'Bring tissues',
        mediaType: MediaType.movie,
      );
      await syncAndCheck();

      await web.acceptRecommendation(profileId, acceptedId);
      recommendations.remove('Past Lives');
      shows['Past Lives'] = expectedShow(
        status: ShowStatus.wantToWatch,
        mediaType: MediaType.movie,
        comments: 'Bring tissues',
      );
      await syncAndCheck();

      await web.deleteRecommendation(profileId, keptId);
      recommendations.remove('Slow Horses');
      await syncAndCheck();
    });

    test(
      'Flutter to web: each Flutter edit arrives on the next sync',
      () async {
        final profileId = await web.createProfile('Flutter edits');
        final device = await Device.joined(database(), profileId);
        final shows = <String, Map<String, Object?>>{};
        final recommendations = <String, Map<String, Object?>>{};
        Future<void> syncAndCheck() async {
          await device.sync();
          await expectBoth(
            device,
            profileId,
            shows: shows,
            recommendations: recommendations,
          );
        }

        await device.showEdits.createShow(
          title: 'Severance',
          service: null,
          status: ShowStatus.watching,
          mediaType: MediaType.tv,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 0},
        );
        await device.showEdits.createShow(
          title: 'Arrival',
          service: null,
          status: ShowStatus.wantToWatch,
          mediaType: MediaType.movie,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 0},
        );
        shows['Severance'] = expectedShow(status: ShowStatus.watching);
        shows['Arrival'] = expectedShow(
          status: ShowStatus.wantToWatch,
          mediaType: MediaType.movie,
        );
        await syncAndCheck();

        await device.showEdits.updateProgress(
          await device.show('Severance'),
          service: null,
          status: ShowStatus.watching,
          isArchived: false,
          payloadUpdates: const {'currentSeason': 1, 'currentEpisode': 1},
        );
        shows['Severance']!['currentEpisode'] = 1;
        await syncAndCheck();

        // What Update Progress writes besides the position.
        await device.showEdits.updateProgress(
          await device.show('Severance'),
          service: 'Apple TV+',
          status: ShowStatus.watching,
          isArchived: false,
          payloadUpdates: const {
            'lastAcknowledgedEpisode': 'S1E2',
            'watchingSpecials': true,
          },
          marks: const [
            (
              season: 0,
              episode: 1,
              state: EpisodeMarkState.watched,
              tmdbEpisodeId: null,
            ),
            (
              season: 1,
              episode: 3,
              state: EpisodeMarkState.skipped,
              tmdbEpisodeId: null,
            ),
          ],
        );
        shows['Severance']!
          ..['service'] = 'Apple TV+'
          ..['lastAcknowledgedEpisode'] = 'S1E2'
          ..['watchingSpecials'] = true
          ..['marks'] = ['S0E1 watched', 'S1E3 skipped'];
        await syncAndCheck();

        final watched = await device.show('Severance');
        await device.showEdits.updateShow(
          watched,
          title: watched.title,
          service: watched.service,
          status: watched.status,
          isArchived: watched.isArchived,
          payloadUpdates: const {'comments': 'Watch with Pat', 'rating': 3},
        );
        shows['Severance']!['comments'] = 'Watch with Pat';
        shows['Severance']!['rating'] = 3;
        await syncAndCheck();

        final noted = await device.show('Severance');
        await device.showEdits.updateShow(
          noted,
          title: noted.title,
          service: noted.service,
          status: noted.status,
          isArchived: true,
        );
        shows['Severance']!['isArchived'] = true;
        await syncAndCheck();

        await device.showEdits.deleteShow(await device.show('Arrival'));
        shows.remove('Arrival');
        await syncAndCheck();

        await device.recommendationEdits.createRecommendation(
          title: 'Slow Horses',
          service: 'Apple TV+',
          notes: 'From Sid',
          mediaType: MediaType.tv,
        );
        await device.recommendationEdits.createRecommendation(
          title: 'Past Lives',
          service: null,
          notes: 'Bring tissues',
          mediaType: MediaType.movie,
        );
        recommendations['Slow Horses'] = expectedRecommendation(
          notes: 'From Sid',
          service: 'Apple TV+',
        );
        recommendations['Past Lives'] = expectedRecommendation(
          notes: 'Bring tissues',
          mediaType: MediaType.movie,
        );
        await syncAndCheck();

        await device.recommendationEdits.acceptRecommendation(
          await device.recommendation('Past Lives'),
          service: null,
        );
        recommendations.remove('Past Lives');
        shows['Past Lives'] = expectedShow(
          status: ShowStatus.wantToWatch,
          mediaType: MediaType.movie,
          comments: 'Bring tissues',
        );
        await syncAndCheck();

        await device.recommendationEdits.deleteRecommendation(
          await device.recommendation('Slow Horses'),
        );
        recommendations.remove('Slow Horses');
        await syncAndCheck();
      },
    );

    test('a title\'s details reach a joining device, and those a device '
        'fetches reach the web and every other profile', () async {
      const tmdbId = 70001;
      Map<String, Object?> details(int episodes) => {
        'id': tmdbId,
        'name': 'Severance',
        'number_of_episodes': episodes,
        'watch_region': 'US',
        'seasons': [
          {'season_number': 1, 'episode_count': episodes},
        ],
      };
      final first = await web.createProfile('Titles one');
      final second = await web.createProfile('Titles two');
      for (final (profileId, extra) in [
        (first, {'tmdbData': details(8)}),
        (second, const <String, Object?>{}),
      ]) {
        await web.addShow(
          profileId,
          title: 'Severance',
          status: ShowStatus.watching,
          extra: {'tmdbId': tmdbId, ...extra},
        );
      }
      final device = await Device.joined(database(), first);
      expect((await device.titleDetails(tmdbId)).$1, details(8));

      await device.fetched(details(9));
      await device.sync();
      final (_, fetchedAt) = await device.titleDetails(tmdbId);
      for (final profileId in [first, second]) {
        expect(await web.showDetails(profileId), {'Severance': details(9)});
      }

      await database().resetAllData();
      final other = await Device.joined(database(), second);
      expect(fetchedAt, isNotNull);
      final taken = await other.titleDetails(tmdbId);
      expect(taken.$1, details(9));
      expect(taken.$2, fetchedAt);
    });

    test(
      'a title found on TMDB on a device reaches the web, as does its undo',
      () async {
        const fjord = TmdbShowBundle(
          tmdbId: 70002,
          rawDetails: {
            'id': 70002,
            'name': 'Fjord Line',
            'watch_region': 'US',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 4,
                'air_date': '2020-01-01',
              },
            ],
          },
          posterUrl: null,
        );
        final profileId = await web.createProfile('Found');
        await web.addShow(
          profileId,
          title: 'fjord',
          status: ShowStatus.watching,
          currentSeason: 1,
          currentEpisode: 2,
        );
        await web.addRecommendation(profileId, title: 'kiln', notes: 'Try it');
        final device = await Device.joined(database(), profileId);

        final undo = await device.showEdits.matchTitle(
          await device.show('fjord'),
          fjord,
        );
        await device.recommendationEdits.matchTitle(
          await device.recommendation('kiln'),
          const TmdbShowBundle(
            tmdbId: 70003,
            rawDetails: {'id': 70003, 'name': 'Kiln', 'watch_region': 'US'},
            posterUrl: null,
          ),
        );
        await device.sync();

        ByName shows(String title, {String? seen}) => {
          title: expectedShow(
            status: ShowStatus.watching,
            season: 1,
            episode: 2,
            lastAcknowledgedEpisode: seen,
          ),
        };
        final recommendations = {
          'Kiln': expectedRecommendation(notes: 'Try it'),
        };
        await expectBoth(
          device,
          profileId,
          shows: shows('Fjord Line', seen: 'S1E4'),
          recommendations: recommendations,
        );
        expect(await web.showDetails(profileId), {
          'Fjord Line': fjord.rawDetails,
        });

        await undo!();
        await device.sync();
        await expectBoth(
          device,
          profileId,
          shows: shows('fjord'),
          recommendations: recommendations,
        );
        expect(await web.showDetails(profileId), {'fjord': null});
      },
    );

    // Scenario 18 in docs/sync-scenarios.md.
    group('a title added on both sides', () {
      const title = 'Silo';
      const tmdbId = 70010;
      const bundle = TmdbShowBundle(
        tmdbId: tmdbId,
        rawDetails: {'id': tmdbId, 'name': title, 'watch_region': 'US'},
        posterUrl: null,
      );
      Future<String> addOnWeb(String profileId) => web.addShow(
        profileId,
        title: title,
        status: ShowStatus.watching,
        currentSeason: 2,
        currentEpisode: 3,
        extra: {'tmdbId': tmdbId, 'comments': 'From the web'},
      );
      Future<void> addOnDevice(Device device) => device.showEdits.createShow(
        title: title,
        service: null,
        status: ShowStatus.watching,
        mediaType: MediaType.tv,
        tmdbBundle: bundle,
        payloadUpdates: const {'comments': 'From the phone'},
      );
      Future<void> expectOne(
        Device device,
        String profileId,
        String webId, {
        int? rating,
      }) async {
        final shows = await device.database.getShows(profileId: profileId);
        expect(shows.map((show) => show.id), [webId]);
        final shown = expectedShow(
          status: ShowStatus.watching,
          season: 2,
          episode: 3,
          comments: 'From the web\n\nFrom the phone',
          rating: rating,
        );
        expect(await device.shows(), {title: shown});
        expect(await web.shows(profileId), {title: shown});
        expect(
          await device.database.countQueuedOperations(profileId: profileId),
          0,
        );
      }

      test('is one show on both after the sync that sends it', () async {
        final profileId = await web.createProfile('Added twice');
        final device = await Device.joined(database(), profileId);
        final webId = await addOnWeb(profileId);
        await addOnDevice(device);
        await device.sync();
        await expectOne(device, profileId, webId);
      });

      test('keeps an edit of the copy combined before it was sent', () async {
        final profileId = await web.createProfile('Combined meanwhile');
        final device = await Device.joined(database(), profileId);
        await addOnDevice(device);
        await device.sync();

        final show = await device.show(title);
        await device.showEdits.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: show.status,
          isArchived: show.isArchived,
          payloadUpdates: const {'rating': 2},
        );
        final webId = await addOnWeb(profileId);
        await device.sync();
        await expectOne(device, profileId, webId, rating: 2);
      });
    });

    // Scenario 8b in docs/sync-scenarios.md.
    for (final (choice, keep) in [
      ('kept, it comes back on both', true),
      ('not kept, it goes from the device too', false),
    ]) {
      test(
        'a show edited on a device and deleted on the web: $choice',
        () async {
          final profileId = await web.createProfile('Deleted elsewhere');
          final showId = await web.addShow(
            profileId,
            title: 'Severance',
            status: ShowStatus.watching,
          );
          final device = await Device.joined(database(), profileId);
          await web.deleteShow(profileId, showId);
          final show = await device.show('Severance');
          await device.showEdits.updateShow(
            show,
            title: show.title,
            service: show.service,
            status: show.status,
            isArchived: show.isArchived,
            payloadUpdates: const {'rating': 2},
          );
          // Held, and still held after the sync that sends it again.
          await device.sync();
          await device.sync();

          await device.decideHeldRow(keep: keep);
          await device.sync();

          await expectBoth(
            device,
            profileId,
            shows: {
              if (keep)
                'Severance': expectedShow(
                  status: ShowStatus.watching,
                  rating: 2,
                ),
            },
            recommendations: const {},
          );
        },
      );
    }

    test(
      'edits to different fields of one show on each side both survive',
      () async {
        final profileId = await web.createProfile('Both at once');
        final showId = await web.addShow(
          profileId,
          title: 'Severance',
          status: ShowStatus.watching,
        );
        final device = await Device.joined(database(), profileId);

        // Neither side has seen the other's edit when it makes its own.
        await web.updateShow(profileId, showId, {'comments': 'Watch with Pat'});
        final show = await device.show('Severance');
        await device.showEdits.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: show.status,
          isArchived: show.isArchived,
          payloadUpdates: const {'rating': 2},
        );
        await device.sync();

        await expectBoth(
          device,
          profileId,
          shows: {
            'Severance': expectedShow(
              status: ShowStatus.watching,
              comments: 'Watch with Pat',
              rating: 2,
            ),
          },
          recommendations: const {},
        );
      },
    );
  });
}
