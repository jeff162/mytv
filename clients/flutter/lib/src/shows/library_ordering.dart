// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';
import 'show_status.dart';

typedef LibraryBuckets = ({
  List<LocalShow> wantToWatch,
  List<LocalShow> watching,
  List<LocalShow> suspended,
  List<LocalShow> archive,
});

typedef SuspendedGroup = ({String name, List<LocalShow> shows});

typedef ArchivedGroups = ({
  List<LocalShow> finishedEarly,
  List<LocalShow> completed,
});

/// Library membership and ordering, mirroring the web `libraryGroups.ts`.
///
/// The shared fixture `test/fixtures/show-parity.json` (`library` section)
/// holds both clients to the same result, so change them together.
/// - A title is in exactly one bucket, by the first that fits: Archive, Want
///   to Watch, Suspended, then Watching. So an archived show on a paused
///   source is in the archive, and a status no bucket is for is in Watching,
///   not hidden.
/// - Want to Watch holds every movie not archived, whatever its status or
///   service, since a movie is never partway.
/// - Titles and group names sort case-insensitively and accent-aware, so
///   "Émile" sorts with E and "fubo" sorts before "Hulu".
/// - Archive splits into "Completed" (alphabetical;
///   `ShowPayloadHelper.isCompletedArchive`, which also picks the card's
///   badge) and "Finished Early" (every other archived show, so none is
///   hidden; most recently watched first, then alphabetical, so ties sort
///   the same in both clients).
/// - Suspended shows group by the name shown on the card (carrier or alias
///   root), watching shows first within a group, then alphabetical.
class LibraryOrdering {
  const LibraryOrdering._();

  /// Approximates the web's `String.localeCompare`: accents are folded and
  /// case is ignored. Dart has no built-in collation, and a plain
  /// `compareTo` puts every accented title after Z.
  static int compareNames(String a, String b) {
    final folded = fold(a).compareTo(fold(b));
    return folded != 0 ? folded : a.compareTo(b);
  }

  /// Compares ignoring case and accents alone, with no tie-break: the web's
  /// `localeCompare` with `sensitivity: "base"`.
  static int compareFolded(String a, String b) => fold(a).compareTo(fold(b));

  static List<LocalShow> sortedByTitle(Iterable<LocalShow> shows) {
    return shows.toList()..sort((a, b) => compareNames(a.title, b.title));
  }

  static LibraryBuckets buckets(
    Iterable<LocalShow> shows,
    List<LocalSource> sources,
  ) {
    final wantToWatch = <LocalShow>[];
    final watching = <LocalShow>[];
    final suspended = <LocalShow>[];
    final archive = <LocalShow>[];
    for (final show in shows) {
      if (show.isArchived) {
        archive.add(show);
      } else if (MovieAvailabilityRules.isMovie(show) ||
          show.status == ShowStatus.wantToWatch) {
        wantToWatch.add(show);
      } else if (SourceHelper.isShowSuspended(show, sources)) {
        suspended.add(show);
      } else {
        watching.add(show);
      }
    }
    return (
      wantToWatch: sortedByTitle(wantToWatch),
      watching: sortedByTitle(watching),
      suspended: sortedByTitle(suspended),
      archive: sortedByTitle(archive),
    );
  }

  static List<SuspendedGroup> suspendedGroups(
    Iterable<LocalShow> shows,
    List<LocalSource> sources,
  ) {
    final grouped = <String, List<LocalShow>>{};
    for (final show in shows) {
      final displaySource = SourceHelper.displaySourceName(
        show.service,
        sources,
      );
      final name = displaySource.isEmpty ? 'Other' : displaySource;
      grouped.putIfAbsent(name, () => <LocalShow>[]).add(show);
    }

    final names = grouped.keys.toList()..sort(compareNames);
    return [
      for (final name in names)
        (
          name: name,
          shows: grouped[name]!
            ..sort((a, b) {
              final aCaughtUp = _isCaughtUp(a);
              final bCaughtUp = _isCaughtUp(b);
              if (aCaughtUp != bCaughtUp) return aCaughtUp ? 1 : -1;
              return compareNames(a.title, b.title);
            }),
        ),
    ];
  }

  static ArchivedGroups archivedGroups(Iterable<LocalShow> shows) {
    final finishedEarly =
        shows
            .where((show) => !ShowPayloadHelper.isCompletedArchive(show.status))
            .toList()
          ..sort((a, b) {
            final byLastWatched = _lastWatchedAtMillis(
              b,
            ).compareTo(_lastWatchedAtMillis(a));
            return byLastWatched != 0
                ? byLastWatched
                : compareNames(a.title, b.title);
          });
    final completed = sortedByTitle(
      shows.where((show) => ShowPayloadHelper.isCompletedArchive(show.status)),
    );
    return (finishedEarly: finishedEarly, completed: completed);
  }

  static bool _isCaughtUp(LocalShow show) => ShowPayloadHelper.isCaughtUp({
    ...ShowPayloadHelper.decodeObjectMap(show.rawJson),
    'status': show.status,
  });

  static int _lastWatchedAtMillis(LocalShow show) {
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    return ShowPayloadHelper.asIntValue(payload['lastWatchedAt']) ?? 0;
  }

  static String fold(String value) {
    final buffer = StringBuffer();
    for (final rune in value.toLowerCase().runes) {
      final char = String.fromCharCode(rune);
      buffer.write(_foldedLetters[char] ?? char);
    }
    return buffer.toString();
  }

  static final Map<String, String> _foldedLetters = _buildFoldedLetters();

  static Map<String, String> _buildFoldedLetters() {
    const groups = <String, String>{
      'a': 'àáâãäåāăą',
      'c': 'çćĉċč',
      'd': 'ďđ',
      'e': 'èéêëēĕėęě',
      'g': 'ĝğġģ',
      'h': 'ĥħ',
      'i': 'ìíîïĩīĭįı',
      'j': 'ĵ',
      'k': 'ķ',
      'l': 'ĺļľŀł',
      'n': 'ñńņňŉ',
      'o': 'òóôõöøōŏő',
      'r': 'ŕŗř',
      's': 'śŝşš',
      't': 'ţťŧ',
      'u': 'ùúûüũūŭůűų',
      'w': 'ŵ',
      'y': 'ýÿŷ',
      'z': 'źżž',
    };
    final map = <String, String>{
      'ß': 'ss',
      'æ': 'ae',
      'œ': 'oe',
      'þ': 'th',
      'ð': 'd',
    };
    groups.forEach((base, accented) {
      for (final rune in accented.runes) {
        map[String.fromCharCode(rune)] = base;
      }
    });
    return map;
  }
}
