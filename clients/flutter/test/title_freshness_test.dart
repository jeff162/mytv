import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/title_freshness.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

// server/tests/titleFreshness.test.ts reads the same cases.
void main() {
  final fixture =
      jsonDecode(
            File('../../test/fixtures/title-freshness.json').readAsStringSync(),
          )
          as Map<String, dynamic>;

  TitleCopy copy(Map<String, dynamic> given, {int? fetchedAt}) => TitleCopy(
    hasDetails: given['hasDetails'] as bool? ?? true,
    hasPoster: given['hasPoster'] as bool? ?? false,
    watchRegion: given['watchRegion'] as String? ?? 'US',
    fetchedAt: fetchedAt ?? given['fetchedAt'] as int?,
  );

  for (final fixtureCase
      in (fixture['newerCopy'] as List).cast<Map<String, dynamic>>()) {
    test('which copy is kept: ${fixtureCase['name']}', () {
      final held = fixtureCase['held'] as Map<String, dynamic>?;
      expect(
        isNewerCopy(
          copy(fixtureCase['offered'] as Map<String, dynamic>),
          held == null ? null : copy(held),
          TitleHolder(
            watchRegion: 'US',
            asksTmdb: fixtureCase['asksTmdb'] as bool? ?? true,
          ),
        ),
        fixtureCase['takes'],
      );
    });
  }

  for (final fixtureCase
      in (fixture['outOfDate'] as List).cast<Map<String, dynamic>>()) {
    test('which titles are fetched again: ${fixtureCase['name']}', () {
      final now = fixture['now'] as int;
      final title = fixtureCase['title'] as Map<String, dynamic>;
      final ageHours = title['ageHours'] as num?;
      bool isDue(Duration maxAge) => isOutOfDate(
        copy(
          title,
          fetchedAt: ageHours == null
              ? null
              : now - (ageHours * 60 * 60 * 1000).round(),
        ),
        watchRegion: 'US',
        maxAge: maxAge,
        now: now,
      );
      expect(isDue(maxTitleAge), fixtureCase['due']);
      expect(isDue(justFetchedAge), fixtureCase['dueForAll']);
    });
  }

  for (final fixtureCase
      in (fixture['refreshedWeekly'] as List).cast<Map<String, dynamic>>()) {
    test('which titles are refreshed weekly: ${fixtureCase['name']}', () {
      expect(
        isRefreshedWeekly(readMediaType(fixtureCase['mediaType'])!, [
          for (final use in fixtureCase['uses'] as List)
            use is Map
                ? (
                    status: use['status'] as String?,
                    isArchived: use['isArchived'] as bool,
                  )
                : null,
        ], ended: hasEnded(fixtureCase['details'] as Map<String, dynamic>)),
        fixtureCase['weekly'],
      );
    });
  }
}
