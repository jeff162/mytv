// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import 'library_ordering.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';

/// Search, sort and letters for the Watch Now and Library lists, mirroring
/// the web `listControls.ts`, which has the rules. The shared fixture
/// `test/fixtures/list-controls.json` holds both clients to the same result,
/// so change them together.
enum ListSort {
  standard,
  title,
  lastWatched,
  recentlyAired,
  episodesLeft,
  recentlyAdded,
  service;

  String label(SortList list) => switch (this) {
    ListSort.standard => switch (list) {
      SortList.caughtUp => 'By next episode',
      SortList.suspended => 'By service',
      _ => 'By outcome',
    },
    ListSort.title => 'Title',
    ListSort.lastWatched => 'Last watched',
    ListSort.recentlyAired => 'Recently aired',
    ListSort.episodesLeft => 'Fewest left',
    ListSort.recentlyAdded => 'Recently added',
    ListSort.service => 'Service',
  };
}

/// Each list's sorts, its usual order first.
enum SortList {
  watchNow([
    ListSort.lastWatched,
    ListSort.recentlyAired,
    ListSort.title,
    ListSort.episodesLeft,
  ]),
  caughtUp([ListSort.standard, ListSort.title, ListSort.lastWatched]),
  all([
    ListSort.title,
    ListSort.recentlyAdded,
    ListSort.lastWatched,
    ListSort.service,
  ]),
  wantToWatch([ListSort.title, ListSort.recentlyAdded, ListSort.service]),
  watching([
    ListSort.title,
    ListSort.lastWatched,
    ListSort.recentlyAdded,
    ListSort.service,
  ]),
  suspended([ListSort.standard, ListSort.title, ListSort.recentlyAdded]),
  archive([
    ListSort.standard,
    ListSort.title,
    ListSort.lastWatched,
    ListSort.recentlyAdded,
  ]);

  const SortList(this.choices);

  final List<ListSort> choices;

  ListSort parse(String? stored) =>
      choices.where((sort) => sort.name == stored).firstOrNull ?? choices.first;
}

bool matchesSearch(String title, String search) {
  final folded = LibraryOrdering.fold(title);
  return LibraryOrdering.fold(
    search,
  ).split(RegExp(r'\s+')).every(folded.contains);
}

List<LocalShow> sortTitles(
  Iterable<LocalShow> shows,
  ListSort sort,
  List<LocalSource> sources,
) {
  // Read once per show rather than on every comparison.
  final payloads = {
    for (final show in shows)
      show.id: ShowPayloadHelper.decodeObjectMap(show.rawJson),
  };
  int time(LocalShow show, String field) =>
      ShowPayloadHelper.asIntValue(payloads[show.id]![field]) ?? 0;
  String aired(LocalShow show) =>
      ShowPayloadHelper.asStringValue(payloads[show.id]!['lastAiredDate']) ??
      '';
  double left(LocalShow show) {
    final payload = payloads[show.id]!;
    final tmdbData = ShowPayloadHelper.extractTmdbData(payload);
    if (!ShowPayloadHelper.hasAiredSeasonData(tmdbData)) {
      return double.infinity;
    }
    return ShowPayloadHelper.watchProgress(
          tmdbData,
          currentSeason:
              ShowPayloadHelper.asIntValue(payload['currentSeason']) ?? 1,
          currentEpisode:
              ShowPayloadHelper.asIntValue(payload['currentEpisode']) ?? 0,
          marks: ShowPayloadHelper.regularMarks(payload),
        )?.unwatched.toDouble() ??
        double.infinity;
  }

  // An unwatched movie's service is where it was watched before it was
  // unarchived, not where it can be watched.
  String service(LocalShow show) =>
      MovieAvailabilityRules.isMovie(show) && !show.isArchived
      ? ''
      : SourceHelper.displaySourceName(show.service, sources);

  int compare(LocalShow a, LocalShow b) => switch (sort) {
    ListSort.standard || ListSort.title => 0,
    ListSort.lastWatched => time(
      b,
      'lastWatchedAt',
    ).compareTo(time(a, 'lastWatchedAt')),
    ListSort.recentlyAdded => time(
      b,
      'createdAt',
    ).compareTo(time(a, 'createdAt')),
    ListSort.recentlyAired => aired(b).compareTo(aired(a)),
    ListSort.episodesLeft => left(a).compareTo(left(b)),
    ListSort.service => switch ((service(a), service(b))) {
      ('', '') => 0,
      ('', _) => 1,
      (_, '') => -1,
      (final nameA, final nameB) => LibraryOrdering.compareNames(nameA, nameB),
    },
  };

  return shows.toList()..sort((a, b) {
    final bySort = compare(a, b);
    if (bySort != 0) return bySort;
    final byTitle = LibraryOrdering.compareNames(a.title, b.title);
    return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
  });
}

String titleLetter(String title) {
  final folded = LibraryOrdering.fold(title.trim());
  if (folded.isEmpty) return '#';
  final first = folded.codeUnitAt(0);
  return first >= 0x61 && first <= 0x7a
      ? String.fromCharCode(first).toUpperCase()
      : '#';
}

/// A list shorter than this scrolls through quickly enough without a strip.
const letterStripMinTitles = 20;

typedef LetterTarget = ({String letter, String id});

/// The letters a title-sorted list has, each with its first title's id.
List<LetterTarget> letterTargets(List<LocalShow> shows) {
  if (shows.length < letterStripMinTitles) return const [];
  final seen = <String>{};
  return [
    for (final show in shows)
      if (titleLetter(show.title) case final letter when seen.add(letter))
        (letter: letter, id: show.id),
  ];
}
