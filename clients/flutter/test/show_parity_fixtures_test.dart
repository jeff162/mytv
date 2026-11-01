import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/library_ordering.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';

void main() {
  final fixture = _loadFixture();
  final cases = (fixture['cases'] as List<dynamic>)
      .whereType<Map<String, dynamic>>();

  for (final fixtureCase in cases) {
    final id = fixtureCase['id'] as String;
    test('show parity fixture: $id', () {
      final show = (fixtureCase['show'] as Map<String, dynamic>)
          .cast<String, Object?>();
      final expected = (fixtureCase['expected'] as Map<String, dynamic>)
          .cast<String, Object?>();
      final sourceSuspended = fixtureCase['sourceSuspended'] == true;
      final suspendedSince = fixtureCase['suspendedSince'] as String?;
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
            final aDate = ShowPayloadHelper.sortDate(
              a.show,
              '1970-01-01T00:00:00.000Z',
            );
            final bDate = ShowPayloadHelper.sortDate(
              b.show,
              '1970-01-01T00:00:00.000Z',
            );
            return bDate.compareTo(aDate);
          });

    expect(
      cases.map((fixtureCase) => fixtureCase.id).toList(),
      fixture['availableNowOrder'],
    );
  });

  test('show parity fixture: library membership and ordering', () {
    final library = fixture['library'] as Map<String, dynamic>;
    final expected = library['expected'] as Map<String, dynamic>;
    final sources = (library['sources'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(
          (source) => LocalSource(
            id: source['id'] as String,
            profileId: 'profile',
            name: source['name'] as String,
            type: 'streaming',
            isActive: source['isActive'] == true,
            updatedAt: '2020-01-01T00:00:00.000Z',
            aliasForSourceId: source['aliasForSourceId'] as String?,
            providedBySourceId: source['providedBySourceId'] as String?,
            suspendedAt: source['suspendedAt'] as String?,
          ),
        )
        .toList();
    final shows = (library['shows'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(
          (show) => LocalShow(
            id: show['id'] as String,
            profileId: 'profile',
            title: show['title'] as String,
            status: show['status'] as String,
            updatedAt: '2020-01-01T00:00:00.000Z',
            service: show['service'] as String?,
            isArchived: show['isArchived'] == true,
            rawJson: jsonEncode(show),
          ),
        )
        .toList();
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
