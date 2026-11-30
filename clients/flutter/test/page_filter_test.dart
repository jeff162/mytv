import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/page_filter.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

void main() {
  final fixture = _loadFixture();
  final rows = [
    for (final (index, row)
        in (fixture['recommenders'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .indexed)
      LocalRecommender(
        id: 'row-$index',
        profileId: 'profile-1',
        parentKind: row['parentKind'] as String,
        parentId: row['parentId'] as String,
        contactId: row['contactId'] as String?,
        name: row['name'] as String,
        createdAt: row['createdAt'] as int,
      ),
  ];
  final shows = [
    for (final show
        in (fixture['shows'] as List<dynamic>).cast<Map<String, dynamic>>())
      LocalShow(
        id: show['id'] as String,
        profileId: 'profile-1',
        title: show['id'] as String,
        status: 'watching',
        updatedAt: 0,
        rawJson: jsonEncode(show),
      ),
  ];
  final recommendations = [
    for (final rec
        in (fixture['recommendations'] as List<dynamic>)
            .cast<Map<String, dynamic>>())
      LocalRecommendation(
        id: rec['id'] as String,
        profileId: 'profile-1',
        title: rec['id'] as String,
        updatedAt: 0,
        rawJson: jsonEncode(rec),
      ),
  ];

  test('page filter fixture: recommender choices', () {
    expect([
      for (final choice in recommenderChoices(rows))
        {'key': choice.key, 'name': choice.name, 'isFriend': choice.isFriend},
    ], fixture['choices']);
  });

  for (final fixtureCase
      in (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('page filter fixture: ${fixtureCase['id']}', () {
      final page = FilterPage.values.byName(fixtureCase['page'] as String);
      final filter = PageFilter.decode(jsonEncode(fixtureCase['filter']));
      final kept = page == FilterPage.recs
          ? filterRecommendations(
              recommendations,
              rows,
              filter,
            ).map((rec) => rec.id)
          : filterShows(shows, rows, filter, page).map((show) => show.id);

      expect(kept.toList(), fixtureCase['expected']);
      expect(effectivePageFilter(filter, page, rows).isOn, fixtureCase['on']);
    });
  }

  test('a stored filter keeps only what is well formed', () {
    final filter = PageFilter.decode(
      jsonEncode({
        'recommendedBy': ['name:jo', 3],
        'ratings': ['ok', 'great'],
        'suggestToOthers': 1,
      }),
    );
    expect(filter.recommendedBy, {'name:jo'});
    expect(filter.ratings, {RatingChoice.ok});
    expect(filter.suggestToOthers, isFalse);
    expect(PageFilter.decode('not json').isOn, isFalse);
    expect(PageFilter.decode(filter.encode()).ratings, {RatingChoice.ok});
    expect(filter.mediaType, isNull);
    expect(
      PageFilter.decode(jsonEncode({'mediaType': 'movie'})).mediaType,
      MediaType.movie,
    );
    expect(
      PageFilter.decode(jsonEncode({'mediaType': 'anime'})).mediaType,
      isNull,
    );
    expect(
      PageFilter.decode(
        const PageFilter(mediaType: MediaType.tv).encode(),
      ).mediaType,
      MediaType.tv,
    );
  });
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/page-filter.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/page-filter.json');
    }
    directory = parent;
  }
}
