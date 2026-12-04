import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';
import 'package:mytv_flutter/src/shows/library_ordering.dart';
import 'package:mytv_flutter/src/shows/movie_availability.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/upcoming.dart';
import 'package:mytv_flutter/src/shows/watch_now_sections.dart';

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
      final localShow = _localShow(id, show);
      final availableNow = WatchNowSections.isAvailableNow(
        localShow,
        suspended: sourceSuspended,
      );
      final newRelease = WatchNowSections.isNewRelease(
        localShow,
        suspended: sourceSuspended,
        suspendedSince: suspendedSince,
      );
      final upcoming = UpcomingRules.upcoming(
        show,
        MovieAvailabilityRules.todayCalendarDate(),
      );

      expect(availableNow, expected['availableNow']);
      expect(newRelease, expected['newRelease']);
      expect(
        _libraryBucket(localShow, sourceSuspended: sourceSuspended),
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
            : {'season': upcoming.season, 'date': upcoming.date},
        expected['upcoming'],
      );
      final afterWatched = ShowPayloadHelper.watchedProgressUpdates(
        show,
        watchedAt: 0,
      );
      expect({
        'currentSeason': afterWatched['currentSeason'],
        'currentEpisode': afterWatched['currentEpisode'],
        'status': afterWatched['status'],
      }, expected['afterWatched']);
      expect(
        ShowPayloadHelper.cardSpecialCount(show),
        expected['specials'] ?? 0,
      );
      final opening = ShowPayloadHelper.progressOpening(show);
      expect({
        'season': opening.season,
        'episode': opening.episode,
      }, expected['opensAt']);
      // The web writes the flag as 0 or 1, and this client as a bool.
      final record = {
        for (final MapEntry(:key, :value) in watchedRecord(show).entries)
          key: value is bool ? (value ? 1 : 0) : value,
      };
      expect(record, expected['watchedRecords'] ?? const <String, Object?>{});
      expect(ShowPayloadHelper.remainingCount(show), expected['remaining']);
    });
  }

  test('show parity fixture: available-now ordering', () {
    final available = [
      for (final fixtureCase in cases)
        if (_localShow(
              fixtureCase['id'] as String,
              (fixtureCase['show'] as Map<String, dynamic>)
                  .cast<String, Object?>(),
            )
            case final show
            when WatchNowSections.isAvailableNow(
              show,
              suspended: fixtureCase['sourceSuspended'] == true,
            ))
          show,
    ];

    expect(
      WatchNowSections.sortAvailableNow(
        available,
      ).map((show) => show.id).toList(),
      fixture['availableNowOrder'],
    );
  });

  test('show parity fixture: caught-up groups', () {
    final caughtUp = fixture['caughtUp'] as Map<String, dynamic>;
    final groups = WatchNowSections.caughtUpGroups(
      _shows(caughtUp['shows'] as List<dynamic>),
      _sources(caughtUp['sources'] as List<dynamic>),
      caughtUp['today'] as String,
    );
    expect({
      for (final MapEntry(:key, :value) in groups.entries)
        key.name: [for (final show in value) show.id],
    }, caughtUp['expected']);
  });

  final upcomingFixture = fixture['upcoming'] as Map<String, dynamic>;
  for (final upcomingCase
      in (upcomingFixture['cases'] as List<dynamic>)
          .cast<Map<String, dynamic>>()) {
    test('show parity upcoming fixture: ${upcomingCase['id']}', () {
      final show = (upcomingCase['show'] as Map<String, dynamic>)
          .cast<String, Object?>();
      final today = upcomingFixture['today'] as String;
      final found = UpcomingRules.upcoming(show, today);
      expect(
        found == null ? null : {'season': found.season, 'date': found.date},
        upcomingCase['expected'],
      );
      expect(UpcomingRules.text(show, today), upcomingCase['text']);
    });
  }

  test('show parity fixture: library membership and ordering', () {
    final library = fixture['library'] as Map<String, dynamic>;
    final expected = library['expected'] as Map<String, dynamic>;
    final sources = _sources(library['sources'] as List<dynamic>);
    final shows = _shows(library['shows'] as List<dynamic>);
    List<String> ids(List<LocalShow> list) =>
        list.map((show) => show.id).toList();

    final buckets = LibraryOrdering.buckets(shows, sources);
    expect(ids(buckets.wantToWatch), expected['wantToWatch']);
    expect(ids(buckets.watching), expected['watching']);
    expect(
      LibraryOrdering.suspendedGroups(buckets.suspended, sources)
          .map((group) => {'name': group.name, 'shows': ids(group.shows)})
          .toList(),
      expected['suspendedGroups'],
    );
    final archived = LibraryOrdering.archivedGroups(buckets.archive);
    expect({
      'finishedEarly': ids(archived.finishedEarly),
      'completed': ids(archived.completed),
    }, expected['archive']);
  });
}

/// A fixture case's show as a stored row. `updatedAt` is 0 so a show with
/// no watch or create time sorts last, as the web's fallback does.
LocalShow _localShow(String id, Map<String, Object?> show) {
  return LocalShow(
    id: id,
    profileId: 'profile',
    title: show['title'] as String,
    status: show['status'] as String,
    updatedAt: 0,
    service: show['service'] as String?,
    isArchived: show['isArchived'] == true,
    rawJson: jsonEncode(show),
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

String _libraryBucket(LocalShow show, {required bool sourceSuspended}) {
  final service = show.service ?? 'Fixture Source';
  final buckets = LibraryOrdering.buckets(
    [
      LocalShow(
        id: show.id,
        profileId: show.profileId,
        title: show.title,
        status: show.status,
        updatedAt: show.updatedAt,
        service: service,
        isArchived: show.isArchived,
        rawJson: show.rawJson,
      ),
    ],
    [
      LocalSource(
        id: 'source',
        profileId: show.profileId,
        name: service,
        type: 'streaming',
        isActive: !sourceSuspended,
        updatedAt: 0,
      ),
    ],
  );
  // A title is in exactly one bucket.
  return [
    if (buckets.wantToWatch.isNotEmpty) 'wantToWatch',
    if (buckets.watching.isNotEmpty) 'watching',
    if (buckets.suspended.isNotEmpty) 'suspended',
    if (buckets.archive.isNotEmpty) 'archive',
  ].single;
}
