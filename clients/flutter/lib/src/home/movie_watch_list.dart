// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../shows/just_watch_credit.dart';
import '../shows/where_to_watch_dialog.dart';
import '../shows/movie_availability.dart';
import '../shows/show_payload_helper.dart';
import '../theme/mytv_theme.dart';
import 'held_layout_builder.dart';
import 'list_controls_bar.dart';
import 'page_filter_sheet.dart';
import 'watch_now_tab_content.dart';

/// The web `movieAvailabilityText`: what a movie card's availability line
/// says.
String movieAvailabilityText(MovieAvailabilityLine line, String today) {
  return switch (line.kind) {
    MovieLineKind.on => 'On ${line.name}',
    MovieLineKind.paused => 'On ${line.name} · paused',
    MovieLineKind.free => 'Free on ${line.name}',
    MovieLineKind.streaming => 'Streaming on ${line.name}',
    MovieLineKind.rent => 'Rent on ${line.name}',
    MovieLineKind.buy => 'Buy on ${line.name}',
    MovieLineKind.notStreaming => 'Not streaming',
    MovieLineKind.coming => switch (line.date) {
      null => 'Release date not announced',
      final date when line.dateKind == 'digital' =>
        'Digital release ${ShowPayloadHelper.formatDate(date)}',
      final date when date.compareTo(today) > 0 =>
        'In theaters ${ShowPayloadHelper.formatDate(date)}',
      final date => 'In theaters since ${ShowPayloadHelper.formatDate(date)}',
    },
  };
}

/// Watch Now's Movies view, a port of the web `MovieWatchList`: the movies
/// not yet watched in three sections ([MovieAvailabilityRules] decides
/// which and in what order). A card follows the show card's layout: the
/// availability line takes the progress line's place and lists every
/// provider, the pencil opens the Notes dialog (where a movie's Delete is),
/// and Watched opens the archive dialog.
class MovieWatchList extends StatelessWidget {
  const MovieWatchList({
    super.key,
    required this.shows,
    required this.libraryShows,
    required this.viewKey,
    required this.sources,
    required this.posterUrlForPath,
    required this.onEditNotes,
    required this.onWatched,
    required this.onAddSource,
    required this.searching,
    this.onClearFilter,
  });

  /// The profile's titles after the page filter; anything not a movie is
  /// left out.
  final List<LocalShow> shows;

  /// Every title in the profile, where a held card finds its show even when
  /// the filter or the rules no longer list it ([HeldLayoutBuilder]).
  final List<LocalShow> libraryShows;

  /// Changes when the page shows another profile or filter, which starts a
  /// new visit for the held layout.
  final String viewKey;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final ValueChanged<LocalShow> onEditNotes;
  final ValueChanged<LocalShow> onWatched;

  /// Makes a provider one of the profile's sources (a streaming source that
  /// is on), from the provider list.
  final Future<void> Function(String name) onAddSource;

  /// A search lists only the sections that hold a match.
  final bool searching;

  /// Given while the page filter is on, as on the Shows view.
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    final today = MovieAvailabilityRules.todayCalendarDate();
    final live = MovieAvailabilityRules.sections(shows, sources, today);
    List<String> ids(List<MovieListing> listings) => [
      for (final listing in listings) listing.movie.id,
    ];
    return HeldLayoutBuilder(
      viewKey: viewKey,
      live: [
        (key: 'available', ids: ids(live.available)),
        (key: 'elsewhere', ids: ids(live.elsewhere)),
        (key: 'coming', ids: ids(live.coming)),
      ],
      libraryShows: libraryShows,
      builder: (context, held) {
        List<MovieListing> listings(String key) => [
          for (final movie in heldSectionShows(held, key))
            (
              movie: movie,
              availability: MovieAvailabilityRules.availability(
                ShowPayloadHelper.extractTmdbData(
                  ShowPayloadHelper.decodeObjectMap(movie.rawJson),
                ),
                sources,
                today,
              ),
            ),
        ];
        return _buildSections(context, today, (
          available: listings('available'),
          elsewhere: listings('elsewhere'),
          coming: listings('coming'),
        ));
      },
    );
  }

  Widget _buildSections(
    BuildContext context,
    String today,
    MovieSectionLists sections,
  ) {
    final palette = MyTvPalette.of(context);
    final total =
        sections.available.length +
        sections.elsewhere.length +
        sections.coming.length;

    if (total == 0) {
      return SliverToBoxAdapter(
        child: searching
            ? SearchEmptyState(onClearFilter: onClearFilter)
            : onClearFilter != null
            ? FilterEmptyState(onClear: onClearFilter!)
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                  'No movies to watch yet. Add one with +.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontStyle: FontStyle.italic,
                    color: palette.textTertiary,
                  ),
                ),
              ),
      );
    }

    Widget section(String label, List<MovieListing> listings, {String? empty}) {
      return SliverMainAxisGroup(
        slivers: [
          PinnedHeaderSliver(
            child: WatchNowSectionHeader(
              label: label,
              background: palette.page.faded(0.9),
              border: palette.border.faded(0.5),
              foreground: palette.textTertiary,
              trailing: listings.isEmpty ? null : '${listings.length}',
            ),
          ),
          if (listings.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
              sliver: SliverToBoxAdapter(
                child: Text(
                  empty!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontStyle: FontStyle.italic,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
              sliver: SliverList.separated(
                itemCount: listings.length,
                separatorBuilder: (_, _) => const SizedBox(height: 16),
                itemBuilder: (context, index) => _MovieCard(
                  listing: listings[index],
                  today: today,
                  sources: sources,
                  posterUrlForPath: posterUrlForPath,
                  onEditNotes: onEditNotes,
                  onWatched: onWatched,
                  onAddSource: onAddSource,
                ),
              ),
            ),
        ],
      );
    }

    return SliverMainAxisGroup(
      slivers: [
        if (!searching || sections.available.isNotEmpty)
          section(
            'AVAILABLE',
            sections.available,
            empty: 'Nothing on your sources yet.',
          ),
        if (sections.elsewhere.isNotEmpty)
          section('ELSEWHERE', sections.elsewhere),
        if (sections.coming.isNotEmpty) section('COMING', sections.coming),
        const SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 96),
          sliver: SliverToBoxAdapter(
            child: JustWatchCredit(textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }
}

class _MovieCard extends StatelessWidget {
  const _MovieCard({
    required this.listing,
    required this.today,
    required this.sources,
    required this.posterUrlForPath,
    required this.onEditNotes,
    required this.onWatched,
    required this.onAddSource,
  });

  final MovieListing listing;
  final String today;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final ValueChanged<LocalShow> onEditNotes;
  final ValueChanged<LocalShow> onWatched;
  final Future<void> Function(String name) onAddSource;

  String? _detailsLine(Map<String, Object?>? tmdbData) {
    final release = ShowPayloadHelper.asStringValue(tmdbData?['release_date']);
    final year = release != null && RegExp(r'^\d{4}').hasMatch(release)
        ? release.substring(0, 4)
        : null;
    final runtime = ShowPayloadHelper.asIntValue(tmdbData?['runtime']);
    final parts = [
      ?year,
      if (runtime != null && runtime > 0) '${runtime ~/ 60}h ${runtime % 60}m',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final show = listing.movie;
    final availability = listing.availability;
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final tmdbData = ShowPayloadHelper.extractTmdbData(payload);
    final details = _detailsLine(tmdbData);
    final isNew =
        availability.section == MovieSection.available &&
        MovieAvailabilityRules.isNewlyAvailable(
          payload,
          DateTime.now().millisecondsSinceEpoch,
        );

    return SurfaceCard(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                WatchNowPoster(
                  url: ShowPayloadHelper.posterUrl(
                    payload,
                    posterUrlForPath,
                    tmdbSize: ShowPayloadHelper.cardPosterSize,
                  ),
                  width: 64,
                  height: 96,
                  radius: 12,
                  placeholderColor: palette.surfaceMuted,
                  placeholderLabel: show.title,
                ),
                if (isNew)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(12),
                      ),
                      child: ColoredBox(
                        color: palette.accent,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            'NEW',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: palette.onAccent,
                              fontSize: 8,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.6,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (details != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            details.toUpperCase(),
                            style: TextStyle(
                              color: palette.textTertiary,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.25,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Notes',
                            onPressed: () => onEditNotes(show),
                            icon: const Icon(Icons.edit_outlined, size: 14),
                            color: palette.textFaint,
                            hoverColor: palette.accentTint,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                          const SizedBox(width: 24),
                        ],
                      ),
                      const SizedBox(height: 2),
                      // Lists every provider, as the show card's progress
                      // line opens Update Progress. Shifted back by its
                      // padding so the text stays in line with the title.
                      Transform.translate(
                        offset: const Offset(-4, 0),
                        child: Tooltip(
                          message: 'Where to watch',
                          child: InkWell(
                            onTap: () => showWhereToWatchDialog(
                              context: context,
                              heading: 'Where to watch',
                              subheading: show.title,
                              tmdbData: ShowPayloadHelper.extractTmdbData(
                                ShowPayloadHelper.decodeObjectMap(show.rawJson),
                              ),
                              sources: sources,
                              onAddSource: onAddSource,
                            ),
                            hoverColor: palette.accentTint,
                            borderRadius: BorderRadius.circular(4),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: Text(
                                movieAvailabilityText(availability.line, today),
                                style: TextStyle(
                                  color: palette.accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: show.isArchived ? null : () => onWatched(show),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        disabledBackgroundColor: palette.surfaceStrong,
                        disabledForegroundColor: palette.textTertiary,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        minimumSize: const Size(0, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.check_circle_outline, size: 13),
                      label: Text(
                        show.isArchived ? 'Archived' : 'Watched',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
