import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/library_ordering.dart';
import 'package:mytv_flutter/src/sources/source_reactivation.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';

void main() {
  final fixture = _loadFixture();
  final cases = (fixture['cases'] as List<dynamic>)
      .whereType<Map<String, dynamic>>();

  final archiveCases =
      ((fixture['archive'] as Map<String, dynamic>)['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
  for (final archiveCase in archiveCases) {
    test('show parity archive fixture: ${archiveCase['id']}', () {
      final show = (archiveCase['show'] as Map<String, dynamic>)
          .cast<String, Object?>();
      final archived = ShowPayloadHelper.isFullyWatched(show)
          ? 'completed'
          : 'archived';
      expect(archived, archiveCase['expected']);
    });
  }

  for (final fixtureCase in cases) {
    final id = fixtureCase['id'] as String;
    test('show parity fixture: $id', () {
      final show = (fixtureCase['show'] as Map<String, dynamic>)
          .cast<String, Object?>();
      final expected = (fixtureCase['expected'] as Map<String, dynamic>)
          .cast<String, Object?>();
      final sourceSuspended = fixtureCase['sourceSuspended'] == true;
      final suspendedSince = (fixtureCase['suspendedSince'] as num?)?.toInt();
      final isArchived =
          ShowPayloadHelper.asBoolValue(show['isArchived']) ?? false;
      final status = ShowPayloadHelper.asStringValue(show['status']) ?? '';
      final availableNow =
          !isArchived &&
          !sourceSuspended &&
          status == 'watching' &&
          ShowPayloadHelper.hasAvailableContent(show);
      final newRelease =
          !availableNow &&
          !(isArchived && status == 'archived') &&
          ShowPayloadHelper.hasNewContent(
            show,
            since: sourceSuspended ? suspendedSince : null,
          );
      final upcoming = ShowPayloadHelper.upcomingSeason(show);

      expect(availableNow, expected['availableNow']);
      expect(newRelease, expected['newRelease']);
      expect(
        _libraryBucket(
          isArchived: isArchived,
          sourceSuspended: sourceSuspended,
        ),
        expected['libraryBucket'],
      );
      expect(ShowPayloadHelper.nextEpisodeLabel(show), expected['nextEpisode']);
      expect(
        ShowPayloadHelper.lastWatchedEpisodeLabel(show),
        expected['lastWatched'],
      );
      expect(ShowPayloadHelper.isCaughtUp(show), expected['caughtUp']);
      expect(ShowPayloadHelper.isFullyWatched(show), expected['fullyWatched']);
      expect(
        ShowPayloadHelper.libraryBadgeStatus(
          show,
          isArchived: isArchived,
          status: status,
          hasNewContent: ShowPayloadHelper.hasNewContent(
            show,
            since: sourceSuspended ? suspendedSince : null,
          ),
        ),
        expected['libraryBadge'],
      );
      expect(
        upcoming == null
            ? null
            : {'season': upcoming.seasonNumber, 'status': upcoming.status},
        expected['upcomingSeason'],
      );
    });
  }

  test('show parity fixture: available-now ordering', () {
    final cases =
        (fixture['cases'] as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .map((fixtureCase) {
              final show = (fixtureCase['show'] as Map<String, dynamic>)
                  .cast<String, Object?>();
              final isArchived =
                  ShowPayloadHelper.asBoolValue(show['isArchived']) ?? false;
              final sourceSuspended = fixtureCase['sourceSuspended'] == true;
              final status =
                  ShowPayloadHelper.asStringValue(show['status']) ?? '';
              final availableNow =
                  !isArchived &&
                  !sourceSuspended &&
                  status == 'watching' &&
                  ShowPayloadHelper.hasAvailableContent(show);
              return (
                id: fixtureCase['id'] as String,
                show: show,
                availableNow: availableNow,
              );
            })
            .where((fixtureCase) => fixtureCase.availableNow)
            .toList()
          ..sort((a, b) {
            final aTime = ShowPayloadHelper.sortTimestamp(a.show, 0);
            final bTime = ShowPayloadHelper.sortTimestamp(b.show, 0);
            return bTime.compareTo(aTime);
          });

    expect(
      cases.map((fixtureCase) => fixtureCase.id).toList(),
      fixture['availableNowOrder'],
    );
  });

  test('show parity fixture: library membership and ordering', () {
    final library = fixture['library'] as Map<String, dynamic>;
    final expected = library['expected'] as Map<String, dynamic>;
    final sources = _sources(library['sources'] as List<dynamic>);
    final shows = _shows(library['shows'] as List<dynamic>);
    List<String> ids(List<LocalShow> list) =>
        list.map((show) => show.id).toList();

    final buckets = LibraryOrdering.buckets(shows, sources);
    expect(ids(buckets.active), expected['active']);
    expect(
      LibraryOrdering.suspendedGroups(buckets.suspended, sources)
          .map((group) => {'name': group.name, 'shows': ids(group.shows)})
          .toList(),
      expected['suspendedGroups'],
    );
    final archived = LibraryOrdering.archivedGroups(buckets.archived);
    expect({
      'finishedEarly': ids(archived.finishedEarly),
      'completed': ids(archived.completed),
    }, expected['archived']);
  });

  test(
    'show parity fixture: shows restored when a source is turned back on',
    () {
      final reactivation = fixture['reactivation'] as Map<String, dynamic>;
      final sources = _sources(reactivation['sources'] as List<dynamic>);
      final source = sources.singleWhere(
        (candidate) => candidate.id == reactivation['reactivate'],
      );
      final shows = _shows(reactivation['shows'] as List<dynamic>);

      final restored = [
        for (final (:show, :badge) in showsToRestoreOnReactivation(
          shows,
          sources,
          source,
        ))
          {
            'id': show.id,
            'badge': badge.type,
            if (badge.type == 'season')
              'season': badge.season
            else
              'count': badge.count,
          },
      ];

      expect(
        restored,
        (reactivation['expected'] as Map<String, dynamic>)['restored'],
      );
    },
  );
}

List<LocalSource> _sources(List<dynamic> fixtureSources) {
  return fixtureSources
      .cast<Map<String, dynamic>>()
      .map(
        (source) => LocalSource(
          id: source['id'] as String,
          profileId: 'profile',
          name: source['name'] as String,
          type: 'streaming',
          isActive: source['isActive'] == true,
          updatedAt: 1577836800000,
          aliasForSourceId: source['aliasForSourceId'] as String?,
          providedBySourceId: source['providedBySourceId'] as String?,
          suspendedAt: (source['suspendedAt'] as num?)?.toInt(),
        ),
      )
      .toList();
}

List<LocalShow> _shows(List<dynamic> fixtureShows) {
  return fixtureShows
      .cast<Map<String, dynamic>>()
      .map(
        (show) => LocalShow(
          id: show['id'] as String,
          profileId: 'profile',
          title: show['title'] as String,
          status: show['status'] as String,
          updatedAt: 1577836800000,
          service: show['service'] as String?,
          isArchived: show['isArchived'] == true,
          rawJson: jsonEncode(show),
        ),
      )
      .toList();
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/show-parity.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/show-parity.json');
    }
    directory = parent;
  }
}

String _libraryBucket({
  required bool isArchived,
  required bool sourceSuspended,
}) {
  if (isArchived) return 'archived';
  if (sourceSuspended) return 'suspended';
  return 'active';
}
