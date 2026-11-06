import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/shows/season_options.dart';

void main() {
  test('seasons list extras first, then by air date, undated last', () {
    final seasons = seasonOptions({
      'seasons': [
        {'season_number': 2, 'name': 'Season 2', 'air_date': '2019-01-01'},
        {'season_number': 3, 'name': 'Season 3'},
        {'season_number': 1, 'name': 'Season 1', 'air_date': '2018-01-01'},
        {'season_number': 0, 'name': 'Specials', 'air_date': '2017-01-01'},
        {'season_number': 4, 'name': 'The Final Chapter'},
      ],
    });

    expect(seasons.map((season) => season.label), [
      'Specials (2017)',
      'The Final Chapter',
      'Season 1 (2018)',
      'Season 2 (2019)',
      'Season 3',
    ]);
    expect(firstRegularSeason(seasons), 1);
    expect(firstRegularSeason(seasonOptions({'seasons': const []})), isNull);
  });
}
