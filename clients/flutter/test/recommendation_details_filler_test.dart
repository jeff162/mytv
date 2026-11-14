import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_details_filler.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

void main() {
  LocalRecommendation rec(String id) => LocalRecommendation(
    id: id,
    profileId: 'profile-1',
    title: id,
    updatedAt: 1,
  );

  // The server's rules, which the web card shows.
  test('the details line reads year, seasons and rating like the web', () {
    final summary = TmdbShowSummary.fromDetails({
      'first_air_date': '2021-07-11',
      'number_of_seasons': 3,
      'vote_average': 7.64,
    });
    expect(summary.year, '2021');
    expect(summary.seasonsCount, 3);
    expect(summary.rating, 76);

    final bare = TmdbShowSummary.fromDetails({
      'first_air_date': '',
      'vote_average': 0,
    });
    expect(bare.year, isNull);
    expect(bare.seasonsCount, isNull);
    expect(bare.rating, isNull, reason: 'no votes is no rating');
  });

  test(
    'each card is fetched once, and the page reloads once per batch',
    () async {
      final pending = <String, Completer<bool>>{};
      var reloads = 0;
      final filler = RecommendationDetailsFiller(
        fill: (r) => (pending[r.id] = Completer<bool>()).future,
        onFilled: () => reloads++,
      );

      filler.request(rec('a'));
      filler.request(rec('a'));
      filler.request(rec('b'));
      expect(pending.keys, ['a', 'b']);

      pending['a']!.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(reloads, 0, reason: 'b is still loading');
      pending['b']!.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(reloads, 1);
    },
  );

  test('a failed fetch waits before trying again', () async {
    var calls = 0;
    Future<bool> failing(LocalRecommendation r) async {
      calls++;
      throw Exception('offline');
    }

    final waiting = RecommendationDetailsFiller(
      fill: failing,
      onFilled: () {},
      retryAfter: const Duration(hours: 1),
    );
    waiting.request(rec('a'));
    await Future<void>.delayed(Duration.zero);
    waiting.request(rec('a'));
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);

    final retrying = RecommendationDetailsFiller(
      fill: failing,
      onFilled: () {},
      retryAfter: Duration.zero,
    );
    retrying.request(rec('a'));
    await Future<void>.delayed(Duration.zero);
    retrying.request(rec('a'));
    await Future<void>.delayed(Duration.zero);
    expect(calls, 3);
  });
}
