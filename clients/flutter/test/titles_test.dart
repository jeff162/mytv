import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/local/title_freshness.dart';
import 'package:mytv_flutter/src/shows/fetched_titles.dart';
import 'package:mytv_flutter/src/shows/show_mutation_service.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/sync/sync_types.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import 'support/test_database.dart';

// What every profile on the device shares about a title. The cases are the
// server's (`server/tests/titles.test.ts`), with the server's copy, which only
// a device takes.
void main() {
  const tv = 100;
  const film = 200;
  const keyless = TitleHolder(watchRegion: 'US', asksTmdb: false);
  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });
  setUp(() => database.resetAllData());

  Map<String, Object?> season(int number, [List<String>? episodes]) => {
    'season_number': number,
    if (episodes != null)
      'episodes': [
        for (final name in episodes) {'name': name},
      ],
  };
  Map<String, Object?> details(
    String name, [
    List<Map<String, Object?>> seasons = const [],
  ]) => {'id': tv, 'name': name, 'seasons': seasons};
  Map<String, Object?> streamingOn(String provider) => {
    'id': film,
    'title': 'Film',
    'watch_providers': {
      'flatrate': [
        {'provider_name': provider},
      ],
    },
  };

  Map<String, Object?> row(
    String id,
    String profileId, {
    MediaType mediaType = MediaType.tv,
    int tmdbId = tv,
    Object? tmdbData,
  }) => {
    'id': id,
    'profileId': profileId,
    'title': 'Typed',
    'mediaType': mediaType.name,
    'tmdbId': tmdbId,
    'tmdbData': tmdbData,
    'updatedAt': 1000,
  };
  Future<void> store(Map<String, Object?> row) => database.upsertShow(
    LocalShow(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      title: 'Typed',
      status: 'watching',
      updatedAt: 1000,
      rawJson: jsonEncode(row),
    ),
  );
  Future<void> addRecommendation(String id, String profileId) =>
      database.upsertRecommendation(
        LocalRecommendation(
          id: id,
          profileId: profileId,
          title: 'Typed',
          updatedAt: 1000,
          rawJson: jsonEncode(row(id, profileId)),
        ),
      );
  Future<LocalShow> show(String id, String profileId) async =>
      (await database.getShow(profileId: profileId, id: id))!;
  Future<Map<String, Object?>> payload(String id, String profileId) async =>
      ShowPayloadHelper.decodeObjectMap((await show(id, profileId)).rawJson);
  Future<bool> fetched(Map<String, Object?> details) => storeFetchedDetails(
    database,
    mediaType: MediaType.tv,
    tmdbId: tv,
    details: details,
  );
  Future<LocalTitle?> title([int tmdbId = tv]) =>
      database.usedTitle(MediaType.tv, tmdbId);
  Future<void> addSource(String profileId, String name) =>
      database.upsertSource(
        LocalSource(
          id: 'src-$profileId',
          profileId: profileId,
          name: name,
          type: 'streaming',
          isActive: true,
          updatedAt: 1000,
        ),
      );

  test('details fetched for one profile reach every row of the title, and are '
      'no edit of it', () async {
    await store(row('a1', 'a'));
    await store(row('b1', 'b'));
    await addRecommendation('r1', 'c');

    expect(await fetched(details('From TMDB')), isTrue);

    final rec = (await database.getRecommendations(profileId: 'c')).single;
    final other = await show('b1', 'b');
    expect([rec.title, other.title], ['From TMDB', 'From TMDB']);
    expect(rec.tmdbData, details('From TMDB'));
    expect((await payload('b1', 'b'))['tmdbData'], details('From TMDB'));
    expect(other.updatedAt, 1000);
    expect((await title())!.fetchedAt, isNotNull);
  });

  test('a fetch keeps the episodes of seasons it does not carry', () async {
    await store(
      row(
        'a1',
        'a',
        tmdbData: details('Show', [
          season(1, ['old']),
          season(2, ['old']),
        ]),
      ),
    );
    await fetched(
      details('Show', [
        season(1),
        season(2, ['new']),
        season(3),
      ]),
    );
    expect((await title())!.details!['seasons'], [
      season(1, ['old']),
      season(2, ['new']),
      season(3),
    ]);
  });

  test('details that come with a show fill in what the title lacks and '
      'replace nothing', () async {
    await store(
      row(
        'a1',
        'a',
        tmdbData: details('Stored', [
          season(1),
          season(2, ['stored']),
        ]),
      ),
    );
    await store(
      row(
        'b1',
        'b',
        tmdbData: details('Sent', [
          season(1, ['sent']),
          season(2, ['sent']),
        ]),
      ),
    );
    expect(
      (await payload('a1', 'a'))['tmdbData'],
      details('Stored', [
        season(1, ['sent']),
        season(2, ['stored']),
      ]),
    );
  });

  test('another title\'s details are not stored', () async {
    final wrong = {'id': tv + 1, 'name': 'Wrong'};
    await store(row('a1', 'a', tmdbData: wrong));
    await storeServerTitle(
      database,
      ServerTitle(
        mediaType: MediaType.tv,
        tmdbId: tv,
        details: wrong,
        fetchedAt: 5000,
      ),
      device: keyless,
      profileId: 'a',
    );
    expect((await show('a1', 'a')).title, 'Typed');
    expect((await title())!.details, isNull);
  });

  test('the server\'s copy replaces an older one, and is dated as it was '
      'there', () async {
    await store(row('a1', 'a', tmdbData: details('First')));
    Future<void> take(String name, int fetchedAt) => storeServerTitle(
      database,
      ServerTitle(
        mediaType: MediaType.tv,
        tmdbId: tv,
        details: details(name),
        fetchedAt: fetchedAt,
      ),
      device: keyless,
      profileId: 'a',
    );

    await take('Second', 2000);
    await take('Older', 1000);
    expect((await show('a1', 'a')).title, 'Second');
    expect((await title())!.fetchedAt, 2000);
  });

  test('the server\'s copy marks a movie new for the device\'s other '
      'profiles, and leaves the synced one to the server', () async {
    for (final profileId in ['a', 'b']) {
      await addSource(profileId, 'Netflix');
      await store(
        row(
          profileId,
          profileId,
          mediaType: MediaType.movie,
          tmdbId: film,
          tmdbData: streamingOn('Max'),
        ),
      );
    }
    await storeServerTitle(
      database,
      ServerTitle(
        mediaType: MediaType.movie,
        tmdbId: film,
        details: streamingOn('Netflix'),
        fetchedAt: 2000,
      ),
      device: keyless,
      profileId: 'a',
    );
    expect((await payload('a', 'a'))['availableSince'], isNull);
    expect((await payload('b', 'b'))['availableSince'], isNotNull);
  });

  test('a title goes with its last row, and an answer that comes after does '
      'not bring it back', () async {
    await store(row('a1', 'a', tmdbData: details('Show')));
    await addRecommendation('r1', 'b');
    await database.deleteEntity(table: 'shows', id: 'a1');
    expect((await title())!.details, isNotNull);

    await database.deleteAllProfileData('b');
    expect(await title(), isNull);
    expect(await fetched(details('Late')), isFalse);
    expect(await title(), isNull);

    // Given another TMDB id, it leaves its old title too.
    await store(row('a1', 'a', tmdbData: details('Show')));
    await store(row('a1', 'a', tmdbId: 101));
    expect(await title(), isNull);
    expect(await title(101), isNotNull);
    expect((await payload('a1', 'a'))['tmdbData'], isNull);
  });

  test('a movie becomes newly available only for the profiles with a source '
      'it is on', () async {
    for (final (profileId, source) in [('a', 'Netflix'), ('b', 'Hulu')]) {
      await addSource(profileId, source);
      await store(
        row(
          profileId,
          profileId,
          mediaType: MediaType.movie,
          tmdbId: film,
          tmdbData: streamingOn('Max'),
        ),
      );
    }
    await storeFetchedDetails(
      database,
      mediaType: MediaType.movie,
      tmdbId: film,
      details: streamingOn('Netflix'),
    );
    expect((await payload('a', 'a'))['availableSince'], isNotNull);
    expect((await payload('b', 'b'))['availableSince'], isNull);
  });

  test('a movie added while another profile holds older details is new only '
      'to that profile', () async {
    for (final profileId in ['a', 'b']) {
      await addSource(profileId, 'Netflix');
    }
    await store(
      row(
        'old',
        'a',
        mediaType: MediaType.movie,
        tmdbId: film,
        tmdbData: streamingOn('Max'),
      ),
    );
    final id =
        await ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => 'b',
        ).createShow(
          title: 'Film',
          service: null,
          status: 'want-to-watch',
          mediaType: MediaType.movie,
          tmdbBundle: TmdbShowBundle(
            tmdbId: film,
            rawDetails: streamingOn('Netflix'),
            posterUrl: null,
          ),
        );
    expect((await payload('old', 'a'))['availableSince'], isNotNull);
    expect((await payload(id, 'b'))['availableSince'], isNull);
    expect((await payload(id, 'b'))['tmdbData'], streamingOn('Netflix'));
  });
}
