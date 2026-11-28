// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../local/local_models.dart';
import '../shows/just_watch_credit.dart';
import '../shows/movie_availability.dart';
import '../shows/show_payload_helper.dart';
import '../theme/mytv_theme.dart';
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

/// Provider kinds that are services to watch on, as opposed to stores.
const _watchOnKinds = {'flatrate', 'free', 'ads'};

const _providerKindLabels = {
  'flatrate': 'Subscription required',
  'free': 'Free',
  'ads': 'Free with ads',
  'rent': 'Rent',
  'buy': 'Buy',
};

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
    required this.sources,
    required this.posterUrlForPath,
    required this.onEditNotes,
    required this.onWatched,
    required this.onAddSource,
    this.onClearFilter,
  });

  /// The profile's titles after the page filter; anything not a movie is
  /// left out.
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final ValueChanged<LocalShow> onEditNotes;
  final ValueChanged<LocalShow> onWatched;

  /// Makes a provider one of the profile's sources (a streaming source that
  /// is on), from the provider list.
  final Future<void> Function(String name) onAddSource;

  /// Given while the page filter is on, as on the Shows view.
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final today = MovieAvailabilityRules.todayCalendarDate();
    final sections = MovieAvailabilityRules.sections(shows, sources, today);
    final total =
        sections.available.length +
        sections.elsewhere.length +
        sections.coming.length;

    if (total == 0) {
      return SliverToBoxAdapter(
        child: onClearFilter != null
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
                            onTap: () => showMovieProvidersDialog(
                              context: context,
                              show: show,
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
                      onPressed: () => onWatched(show),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.inverse,
                        foregroundColor: palette.onInverse,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        minimumSize: const Size(0, 30),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.check_circle_outline, size: 13),
                      label: const Text(
                        'Watched',
                        style: TextStyle(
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

/// Every provider of a movie by kind, with the JustWatch credit, as the
/// web's `MovieProvidersModal`. A service to watch on (not a store to rent
/// or buy from) that is not a source offers Add as source, through
/// [onAddSource].
///
/// The dialog keeps the [sources] it opened with, as a page over the home
/// screen does, so a service added here is marked as a source by name
/// until it closes; the card beneath moves with the home screen.
Future<void> showMovieProvidersDialog({
  required BuildContext context,
  required LocalShow show,
  required List<LocalSource> sources,
  required Future<void> Function(String name) onAddSource,
}) {
  final added = <String>{};
  String? adding;
  final tmdbData = ShowPayloadHelper.extractTmdbData(
    ShowPayloadHelper.decodeObjectMap(show.rawJson),
  );
  final groups = MovieAvailabilityRules.providers(tmdbData, sources);
  final tmdbLink = switch (tmdbData?['watch_providers']) {
    final Map<Object?, Object?> providers => Uri.tryParse(
      ShowPayloadHelper.asStringValue(providers['link']) ?? '',
    ),
    _ => null,
  };

  return showDialog<void>(
    context: context,
    barrierColor: MyTvColors.zinc900.withValues(alpha: 0.4),
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        final palette = MyTvPalette.of(context);
        final isPhone = MediaQuery.sizeOf(context).width < 640;
        Future<void> addAsSource(String name) async {
          setDialogState(() => adding = name);
          try {
            await onAddSource(name);
            added.add(name);
          } finally {
            if (context.mounted) setDialogState(() => adding = null);
          }
        }

        return Dialog(
          alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
          insetPadding: EdgeInsets.fromLTRB(16, 16, 16, isPhone ? 96 : 16),
          backgroundColor: palette.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 384,
              maxHeight: MediaQuery.sizeOf(context).height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Where to watch',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                fontStyle: FontStyle.italic,
                                color: palette.text,
                              ),
                            ),
                            Text(
                              show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 20),
                        color: palette.textTertiary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Flexible(
                    child: SingleChildScrollView(
                      child: groups.isEmpty
                          ? Text(
                              'No streaming, rental or purchase options in your '
                              'region yet.',
                              style: TextStyle(
                                fontSize: 14,
                                fontStyle: FontStyle.italic,
                                color: palette.textTertiary,
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 16,
                              children: [
                                for (final group in groups)
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    spacing: 4,
                                    children: [
                                      Text(
                                        _providerKindLabels[group.kind]!
                                            .toUpperCase(),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 1,
                                          color: palette.textTertiary,
                                        ),
                                      ),
                                      for (final provider in group.providers)
                                        _ProviderRow(
                                          provider: provider,
                                          added: added.contains(provider.name),
                                          adding: adding == provider.name,
                                          onAdd:
                                              adding == null &&
                                                  _watchOnKinds.contains(
                                                    group.kind,
                                                  )
                                              ? () => addAsSource(provider.name)
                                              : null,
                                          offersAdd: _watchOnKinds.contains(
                                            group.kind,
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Divider(height: 1, color: palette.border),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Expanded(child: JustWatchCredit()),
                      if (tmdbLink != null && tmdbLink.hasScheme)
                        TextButton.icon(
                          onPressed: () async {
                            try {
                              await launchUrl(
                                tmdbLink,
                                mode: LaunchMode.externalApplication,
                              );
                            } catch (e) {
                              debugPrint('Opening $tmdbLink failed: $e');
                            }
                          },
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.open_in_new, size: 12),
                          label: const Text(
                            'Details on TMDB',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    required this.provider,
    required this.added,
    required this.adding,
    required this.offersAdd,
    required this.onAdd,
  });

  final MovieProvider provider;

  /// Made a source while the dialog is open.
  final bool added;
  final bool adding;

  /// A service to watch on that is not a source, so Add as source shows.
  final bool offersAdd;

  /// Null while another add is running.
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final source =
        provider.source ?? (added ? (name: provider.name, active: true) : null);
    return Row(
      children: [
        Expanded(
          child: Text(
            provider.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: palette.text),
          ),
        ),
        if (source == null && offersAdd)
          TextButton(
            onPressed: onAdd,
            style: TextButton.styleFrom(
              foregroundColor: palette.accent,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(0, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              adding ? 'Adding…' : 'Add as source',
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
        if (source != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: source.active
                  ? palette.positiveTint
                  : palette.warning.background,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                source.active ? 'YOUR SOURCE' : 'PAUSED',
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.8,
                  color: source.active
                      ? palette.positive
                      : palette.warning.foreground,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
