// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import 'library_ordering.dart';
import 'show_payload_helper.dart';
import 'title_identity.dart';

enum MovieSection { available, elsewhere, coming }

/// What a movie card's availability line says. `name` is set for the kinds
/// that name a service; `date` and `dateKind` (`digital` or `theatrical`)
/// for [MovieLineKind.coming], both null when no date is known.
enum MovieLineKind {
  on,
  paused,
  free,
  streaming,
  rent,
  buy,
  notStreaming,
  coming,
}

class MovieAvailabilityLine {
  const MovieAvailabilityLine(this.kind, {this.name, this.date, this.dateKind});

  final MovieLineKind kind;
  final String? name;
  final String? date;
  final String? dateKind;

  /// The web's `MovieAvailabilityLine` shape, which the shared fixture uses.
  Map<String, Object?> toJson() => switch (kind) {
    MovieLineKind.notStreaming => {'kind': 'notStreaming'},
    MovieLineKind.coming => {
      'kind': 'coming',
      'date': date,
      'dateKind': dateKind,
    },
    _ => {'kind': kind.name, 'name': name},
  };
}

class MovieAvailability {
  const MovieAvailability(this.section, this.line);

  final MovieSection section;
  final MovieAvailabilityLine line;
}

/// One provider in a movie's provider list, with the matching source's
/// display name and whether it is on, when it is one of the sources.
typedef MovieProvider = ({String name, ({String name, bool active})? source});

typedef MovieListing = ({LocalShow movie, MovieAvailability availability});

typedef MovieSectionLists = ({
  List<MovieListing> available,
  List<MovieListing> elsewhere,
  List<MovieListing> coming,
});

/// Where a movie not yet watched is listed on Watch Now's Movies view, and
/// what its card's availability line says, mirroring the web
/// `movieAvailability.ts`, which explains the rules. The shared fixture
/// `test/fixtures/movie-availability.json` holds both clients to the same
/// results, so change them together.
class MovieAvailabilityRules {
  const MovieAvailabilityRules._();

  /// The provider kinds in the order the provider list shows them.
  static const providerKinds = ['flatrate', 'free', 'ads', 'rent', 'buy'];
  static const _includedKinds = ['flatrate', 'free', 'ads'];

  static const comingAfterTheatricalDays = 183;

  /// How long a movie that has just become available carries the NEW strip.
  static const newAvailable = Duration(days: 7);

  static const _digitalRelease = 4;
  static const _theatricalReleases = {2, 3};
  static final _datePrefix = RegExp(r'^(\d{4}-\d{2}-\d{2})');

  /// Today's local date as `YYYY-MM-DD`, as the web's `todayCalendarDate`.
  static String todayCalendarDate([DateTime? now]) {
    final date = now ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }

  static List<String> _providerNames(Object? providers) =>
      SourceHelper.byDisplayPriority(
        providers,
      ).map((name) => name.trim()).where((name) => name.isNotEmpty).toList();

  static LocalSource? _sourceForProvider(
    String name,
    List<LocalSource> sources,
  ) {
    final key = name.toLowerCase();
    final sorted = [...sources]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return sorted.where((source) {
      return source.name.trim().toLowerCase() == key ||
          (source.type == 'ota' &&
              (source.networkName ?? '').trim().toLowerCase() == key);
    }).firstOrNull;
  }

  static Map<Object?, Object?>? _providers(Map<String, Object?>? tmdbData) {
    final providers = tmdbData?['watch_providers'];
    return providers is Map ? providers : null;
  }

  /// Where a watched movie may have been watched, for the archive dialog's
  /// "Watched on" field, as the web's `watchedOnSuggestions`: the sources
  /// it is included on and that are on, then the rest it is on (a paused
  /// source, a store to rent or buy from that is a source), each by alias
  /// root; and the field's starting value, the included source when there
  /// is exactly one.
  static ({List<String> matches, String? prefill}) watchedOnSuggestions(
    Map<String, Object?>? tmdbData,
    List<LocalSource> sources,
  ) {
    final all = _providers(tmdbData);
    final included = <String>[];
    final others = <String>[];
    final seen = <String>{};
    for (final kind in providerKinds) {
      for (final name in _providerNames(all?[kind])) {
        final source = _sourceForProvider(name, sources);
        if (source == null) continue;
        final root = SourceHelper.aliasRootSource(source, sources);
        if (!seen.add(root.id)) continue;
        final isIncluded =
            _includedKinds.contains(kind) &&
            SourceHelper.effectiveActive(source, sources);
        (isIncluded ? included : others).add(root.name);
      }
    }
    return (
      matches: [...included, ...others],
      prefill: included.length == 1 ? included.single : null,
    );
  }

  /// Every provider by kind, for the card's provider list. Kinds with none
  /// are left out.
  static List<({String kind, List<MovieProvider> providers})> providers(
    Map<String, Object?>? tmdbData,
    List<LocalSource> sources,
  ) {
    final all = _providers(tmdbData);
    return [
      for (final kind in providerKinds)
        (
          kind: kind,
          providers: [
            for (final name in _providerNames(all?[kind]))
              (
                name: name,
                source: switch (_sourceForProvider(name, sources)) {
                  null => null,
                  final source => (
                    name: SourceHelper.displaySourceName(source.name, sources),
                    active: SourceHelper.effectiveActive(source, sources),
                  ),
                },
              ),
          ],
        ),
    ].where((group) => group.providers.isNotEmpty).toList();
  }

  static String? _earliestDate(Iterable<Object?> values) {
    final days =
        values
            .whereType<String>()
            .map((value) => _datePrefix.firstMatch(value)?.group(1))
            .whereType<String>()
            .toList()
          ..sort();
    return days.firstOrNull;
  }

  static ({String? digital, String? theatrical}) _releaseDates(
    Map<String, Object?>? data,
  ) {
    final results = switch (data?['release_dates']) {
      final Map<Object?, Object?> dates => dates['results'],
      _ => null,
    };
    final entries = <Map<Object?, Object?>>[
      if (results is List)
        for (final result in results)
          if (result is Map && result['release_dates'] is List)
            for (final entry in result['release_dates'] as List)
              if (entry is Map) entry,
    ];
    int? type(Map<Object?, Object?> entry) =>
        ShowPayloadHelper.asIntValue(entry['type']);
    return (
      digital: _earliestDate(
        entries
            .where((entry) => type(entry) == _digitalRelease)
            .map((entry) => entry['release_date']),
      ),
      theatrical:
          _earliestDate(
            entries
                .where((entry) => _theatricalReleases.contains(type(entry)))
                .map((entry) => entry['release_date']),
          ) ??
          _earliestDate([data?['release_date']]),
    );
  }

  /// The calendar date [days] before a `YYYY-MM-DD` date.
  static String _calendarDaysBefore(String day, int days) {
    final parts = day.split('-').map(int.parse).toList();
    final date = DateTime.utc(parts[0], parts[1], parts[2] - days);
    return date.toIso8601String().substring(0, 10);
  }

  /// The store to name for rent or buy, as the web's `preferredStore`: the
  /// first that is one of the sources, by its display name, else TMDB's
  /// first.
  static String? _preferredStore(Object? providers, List<LocalSource> sources) {
    final names = _providerNames(providers);
    for (final name in names) {
      final source = _sourceForProvider(name, sources);
      if (source != null) {
        return SourceHelper.displaySourceName(source.name, sources);
      }
    }
    return names.firstOrNull;
  }

  /// [today] is the local calendar date ([todayCalendarDate]).
  static MovieAvailability availability(
    Map<String, Object?>? tmdbData,
    List<LocalSource> sources,
    String today,
  ) {
    final providers = _providers(tmdbData);

    String? paused;
    String? free;
    String? streaming;
    for (final kind in _includedKinds) {
      for (final name in _providerNames(providers?[kind])) {
        final source = _sourceForProvider(name, sources);
        if (source == null) {
          if (kind == 'flatrate') {
            streaming ??= name;
          } else {
            free ??= name;
          }
          continue;
        }
        final display = SourceHelper.displaySourceName(source.name, sources);
        if (SourceHelper.effectiveActive(source, sources)) {
          return MovieAvailability(
            MovieSection.available,
            MovieAvailabilityLine(MovieLineKind.on, name: display),
          );
        }
        paused ??= display;
      }
    }
    MovieAvailability elsewhere(MovieLineKind kind, [String? name]) =>
        MovieAvailability(
          MovieSection.elsewhere,
          MovieAvailabilityLine(kind, name: name),
        );
    MovieAvailability coming(String? date, String? dateKind) =>
        MovieAvailability(
          MovieSection.coming,
          MovieAvailabilityLine(
            MovieLineKind.coming,
            date: date,
            dateKind: dateKind,
          ),
        );

    if (paused != null) return elsewhere(MovieLineKind.paused, paused);
    if (free != null) return elsewhere(MovieLineKind.free, free);
    final rent = _preferredStore(providers?['rent'], sources);
    if (rent != null) return elsewhere(MovieLineKind.rent, rent);
    if (streaming != null) return elsewhere(MovieLineKind.streaming, streaming);
    final buy = _preferredStore(providers?['buy'], sources);
    if (buy != null) return elsewhere(MovieLineKind.buy, buy);

    final (:digital, :theatrical) = _releaseDates(tmdbData);
    if (digital != null) {
      return digital.compareTo(today) > 0
          ? coming(digital, 'digital')
          : elsewhere(MovieLineKind.notStreaming);
    }
    if (theatrical == null) return coming(null, null);
    final windowStart = _calendarDaysBefore(today, comingAfterTheatricalDays);
    if (theatrical.compareTo(windowStart) >= 0) {
      return coming(theatrical, 'theatrical');
    }
    return elsewhere(MovieLineKind.notStreaming);
  }

  static bool isMovie(LocalShow show) =>
      ShowPayloadHelper.extractMediaTypeFromShow(show) == MediaType.movie;

  /// When a refresh found the movie available, for its NEW strip, as the
  /// web's `availableSinceAfterRefresh`, which explains the rule.
  static int? availableSinceAfterRefresh({
    required Map<String, Object?>? previousTmdbData,
    required Map<String, Object?>? nextTmdbData,
    required int? availableSince,
    required List<LocalSource> sources,
    required int now,
    required String today,
  }) {
    if (availability(nextTmdbData, sources, today).section !=
        MovieSection.available) {
      return null;
    }
    if (availableSince != null) return availableSince;
    if (previousTmdbData == null) return null;
    return availability(previousTmdbData, sources, today).section ==
            MovieSection.available
        ? null
        : now;
  }

  static bool isNewlyAvailable(Map<String, Object?> payload, int now) {
    final since = ShowPayloadHelper.asIntValue(payload['availableSince']);
    return since != null && now - since < newAvailable.inMilliseconds;
  }

  /// Watch Now's Movies view: every movie not archived, by section, in the
  /// web `watchNowMovieSections` order.
  static MovieSectionLists sections(
    Iterable<LocalShow> shows,
    List<LocalSource> sources,
    String today,
  ) {
    final listed = <MovieListing>[
      for (final show in shows)
        if (isMovie(show) && !show.isArchived)
          (
            movie: show,
            availability: availability(
              ShowPayloadHelper.extractTmdbData(
                ShowPayloadHelper.decodeObjectMap(show.rawJson),
              ),
              sources,
              today,
            ),
          ),
    ];
    int added(LocalShow show) =>
        ShowPayloadHelper.asIntValue(
          ShowPayloadHelper.decodeObjectMap(show.rawJson)['createdAt'],
        ) ??
        0;
    int byAdded(MovieListing a, MovieListing b) {
      final byTime = added(b.movie).compareTo(added(a.movie));
      return byTime != 0
          ? byTime
          : LibraryOrdering.compareNames(a.movie.title, b.movie.title);
    }

    String? comingDate(MovieListing listing) => listing.availability.line.date;
    List<MovieListing> inSection(MovieSection section) => listed
        .where((listing) => listing.availability.section == section)
        .toList();

    return (
      available: inSection(MovieSection.available)..sort(byAdded),
      elsewhere: inSection(MovieSection.elsewhere)..sort(byAdded),
      coming: inSection(MovieSection.coming)
        ..sort((a, b) {
          final dateA = comingDate(a);
          final dateB = comingDate(b);
          if (dateA != dateB) {
            if (dateA == null) return 1;
            if (dateB == null) return -1;
            return dateA.compareTo(dateB);
          }
          return LibraryOrdering.compareNames(a.movie.title, b.movie.title);
        }),
    );
  }
}
