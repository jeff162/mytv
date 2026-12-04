// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../shows/list_controls.dart';
import '../shows/movie_availability.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/show_status.dart';
import '../shows/upcoming.dart';
import '../shows/watch_now_sections.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'held_layout_builder.dart';
import 'letter_strip.dart';
import 'list_controls_bar.dart';
import 'movie_watch_list.dart';
import 'page_filter_sheet.dart';
import 'page_header.dart';
import 'scroll_to_top.dart';

/// Watch Now's tabs, the web's `VIEWS`. The name is what is remembered.
enum WatchNowView {
  available('Available', SortList.watchNow),
  caughtUp('Caught Up', SortList.caughtUp),
  movies('Movies', null);

  const WatchNowView(this.label, this.sortList);

  final String label;

  /// Null where the list has one order.
  final SortList? sortList;

  /// Anything not a tab reads as Available.
  static WatchNowView parse(String? stored) =>
      values.where((view) => view.name == stored).firstOrNull ?? available;
}

/// Watch Now, styled after the web `WatchNow` page, which says what each tab
/// lists: an in-page header, the tabs, pinned section headings (the web's
/// sticky ones), and the same card treatments. Sizes come from the web
/// Tailwind classes, and colors from [MyTvPalette] roles whose light values
/// are the web's, so the two can be compared directly. The Movies tab is
/// [MovieWatchList]. Only the open tab is laid out and held for the visit, so
/// a card can outlive its place in the rules; it then shows what became of
/// the show.
class WatchNowTabContent extends StatelessWidget {
  const WatchNowTabContent({
    super.key,
    required this.shows,
    required this.onRefresh,
    required this.controls,
    required this.libraryShows,
    required this.viewKey,
    required this.listKey,
    required this.sources,
    required this.posterUrlForPath,
    required this.onAddShow,
    required this.onStartWatchingNewRelease,
    required this.onDismissNewRelease,
    required this.onMarkShowWatched,
    required this.onWatchLater,
    required this.onCaughtUp,
    required this.onUpdateProgress,
    required this.onOpenSpecials,
    required this.onEditNotes,
    required this.onArchive,
    required this.onThereIsMore,
    required this.onAddMovieSource,
    required this.view,
    required this.onViewChanged,
    this.profileButton,
    this.filterButton,
    this.onClearFilter,
  });

  final List<LocalShow> shows;

  /// Every title in the profile, where a held card finds its show even when
  /// the filter or the rules no longer list it ([HeldLayoutBuilder]).
  final List<LocalShow> libraryShows;

  /// Changes when the page shows another profile or filter, which starts a
  /// new visit for the held layout.
  final String viewKey;

  /// The profile and filter as the user chose them, which with the page's
  /// own choices decides when it scrolls to the top ([ScrollToTop]).
  final String listKey;

  /// Pull to refresh; the spinner shows until it completes.
  final Future<void> Function() onRefresh;

  final ListControls controls;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onStartWatchingNewRelease;
  final ValueChanged<LocalShow> onDismissNewRelease;
  final ValueChanged<LocalShow> onMarkShowWatched;

  /// Puts a show aside, or back to watching when it is.
  final ValueChanged<LocalShow> onWatchLater;

  /// The user says there is nothing to watch of a show nothing is known to
  /// have aired of.
  final ValueChanged<LocalShow> onCaughtUp;
  final ValueChanged<LocalShow> onUpdateProgress;

  /// Update Progress at the specials, from a card's line naming them.
  final ValueChanged<LocalShow> onOpenSpecials;
  final ValueChanged<LocalShow> onEditNotes;

  /// Opens the archive dialog: a movie card's Watched, or an ended show's
  /// Archive.
  final ValueChanged<LocalShow> onArchive;

  /// The user says there is something to watch after all, undoing
  /// [onCaughtUp].
  final ValueChanged<LocalShow> onThereIsMore;

  /// Add as source in a movie's provider list.
  final Future<void> Function(String name) onAddMovieSource;
  final WatchNowView view;
  final ValueChanged<WatchNowView> onViewChanged;
  final Widget? profileButton;

  /// The page filter's header button, beside Add.
  final Widget? filterButton;

  /// Clears the page filter; given while it is on, when an empty list shows
  /// that nothing matches it in place of the page's empty copy.
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    final listed = [
      for (final show in shows)
        if (matchesSearch(show.title, controls.search)) show,
    ];
    return HeldLayoutBuilder(
      viewKey: '${view.name}|${controls.viewKey}|$viewKey',
      live: [
        for (final (:key, :shows) in _liveSections(listed))
          (key: key, ids: [for (final show in shows) show.id]),
      ],
      libraryShows: libraryShows,
      builder: (context, sections) => _buildPage(
        context,
        listed: listed,
        newReleases: heldSectionShows(sections, 'newReleases'),
        groups: [
          for (final section in sections)
            if (section.key != 'newReleases') section,
        ],
      ),
    );
  }

  /// What the open tab lists, by the rules.
  List<HeldSection> _liveSections(List<LocalShow> listed) {
    switch (view) {
      case WatchNowView.movies:
        return const [];
      case WatchNowView.caughtUp:
        final groups = WatchNowSections.caughtUpGroups(listed, sources, _today);
        if (controls.sort == ListSort.standard) {
          return [
            for (final MapEntry(:key, :value) in groups.entries)
              (key: key.name, shows: value),
          ];
        }
        return [
          (
            key: 'list',
            shows: sortTitles(
              [for (final group in groups.values) ...group],
              controls.sort,
              sources,
            ),
          ),
        ];
      case WatchNowView.available:
        final live = WatchNowSections.sections(listed, sources);
        return [
          (key: 'newReleases', shows: live.newReleases),
          (
            key: 'list',
            // Last watched is the rule's own order, which counts a show never
            // watched from when it was added.
            shows: controls.sort == SortList.watchNow.choices.first
                ? live.availableNow
                : sortTitles(live.availableNow, controls.sort, sources),
          ),
        ];
    }
  }

  static String get _today => MovieAvailabilityRules.todayCalendarDate();

  static const _groupTitles = {
    'coming': 'COMING',
    'noDate': 'NO DATE YET',
    'ended': 'ENDED',
  };

  Widget _buildPage(
    BuildContext context, {
    required List<LocalShow> listed,
    required List<LocalShow> newReleases,
    required List<HeldSection> groups,
  }) {
    final palette = MyTvPalette.of(context);
    final cards = [for (final group in groups) ...group.shows];

    return LetterStripLayer(
      titles: view != WatchNowView.movies && controls.sort == ListSort.title
          ? cards
          : const [],
      builder: (jumper) => RefreshIndicator(
        onRefresh: onRefresh,
        color: palette.accent,
        backgroundColor: palette.surface,
        child: CustomScrollView(
          slivers: [
            ScrollToTop(
              listKey: '${view.name}|${controls.viewKey}|$listKey',
              sliver: SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: PageHeader(
                    title: 'Watch Now',
                    subtitle: 'Find something to watch now',
                    leading: profileButton,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        ?filterButton,
                        PageAddButton(
                          tooltip: 'Add title',
                          onPressed: onAddShow,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  spacing: 16,
                  children: [
                    ListControlsBar(
                      controls: controls,
                      sortList: view.sortList,
                    ),
                    _ViewTabs(value: view, onChanged: onViewChanged),
                  ],
                ),
              ),
            ),
            if (view == WatchNowView.movies)
              MovieWatchList(
                shows: listed,
                searching: controls.searching,
                libraryShows: libraryShows,
                viewKey: '${controls.viewKey}|$viewKey',
                sources: sources,
                posterUrlForPath: posterUrlForPath,
                onEditNotes: onEditNotes,
                onWatched: onArchive,
                onAddSource: onAddMovieSource,
                onClearFilter: onClearFilter,
              )
            else ...[
              if (newReleases.isNotEmpty)
                SliverMainAxisGroup(
                  slivers: [
                    PinnedHeaderSliver(
                      child: WatchNowSectionHeader(
                        label: 'NEW RELEASES',
                        // Blended onto the page first: content scrolls under this
                        // pinned header, and a dark palette's tint is see-through.
                        background: Color.alphaBlend(
                          palette.accentTint,
                          palette.page,
                        ),
                        border: palette.accentBorder.faded(0.5),
                        foreground: palette.accent,
                        countForeground: palette.onAccent,
                        showDot: true,
                        count: newReleases.length,
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                      sliver: SliverList.separated(
                        itemCount: newReleases.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) =>
                            _buildNewReleaseCard(context, newReleases[index]),
                      ),
                    ),
                  ],
                ),
              for (final group in groups)
                _buildGroup(context, group, jumper, last: group == groups.last),
              if (cards.isEmpty)
                SliverToBoxAdapter(
                  child: controls.searching
                      // Nothing is said while New Releases above has the match.
                      ? newReleases.isEmpty
                            ? SearchEmptyState(onClearFilter: onClearFilter)
                            : const SizedBox(height: 32)
                      : onClearFilter != null
                      ? FilterEmptyState(onClear: onClearFilter!)
                      : Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Text(
                            view == WatchNowView.available
                                ? 'Nothing to watch right now.'
                                : 'No caught-up shows.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              fontStyle: FontStyle.italic,
                              color: palette.textTertiary,
                            ),
                          ),
                        ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// One group of cards, under a heading unless it is the whole list.
  Widget _buildGroup(
    BuildContext context,
    HeldSection group,
    TitleJumper jumper, {
    required bool last,
  }) {
    final palette = MyTvPalette.of(context);
    final title = _groupTitles[group.key];
    return SliverMainAxisGroup(
      slivers: [
        if (title != null)
          PinnedHeaderSliver(
            child: WatchNowSectionHeader(
              label: title,
              background: palette.page,
              border: palette.border.faded(0.5),
              foreground: palette.textTertiary,
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            20,
            title == null ? 4 : 16,
            20,
            last ? 96 : 40,
          ),
          sliver: SliverList.separated(
            itemCount: group.shows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 16),
            itemBuilder: (context, index) => TitleAnchor(
              jumper: jumper,
              id: group.shows[index].id,
              child: _buildWatchNowCard(context, group.shows[index]),
            ),
          ),
        ),
      ],
    );
  }

  /// The card's wide button, as the web's `WatchNowShowCard`, which says why
  /// Archive and There's More are only on the Caught Up tab.
  ({String label, IconData icon, ValueChanged<LocalShow>? onPressed})
  _cardAction(
    LocalShow show, {
    required bool canWatch,
    required bool waiting,
    required bool hasAired,
    required bool caughtUp,
  }) {
    const check = Icons.check_circle_outline;
    if (canWatch) {
      return (label: 'Watched', icon: check, onPressed: onMarkShowWatched);
    }
    if (show.isArchived) {
      return (label: 'Archived', icon: check, onPressed: null);
    }
    if (show.status == ShowStatus.wantToWatch) {
      return (label: 'Want to Watch', icon: check, onPressed: null);
    }
    if (waiting && view == WatchNowView.caughtUp) {
      if (!hasAired) {
        return (
          label: "There's More",
          icon: Icons.replay,
          onPressed: onThereIsMore,
        );
      }
      if (WatchNowSections.caughtUpGroup(show, _today) == CaughtUpGroup.ended) {
        return (
          label: 'Archive',
          icon: Icons.archive_outlined,
          onPressed: onArchive,
        );
      }
    }
    return (
      label: caughtUp ? 'Caught Up' : 'Watched',
      icon: check,
      onPressed: null,
    );
  }

  Widget _buildNewReleaseCard(BuildContext context, LocalShow show) {
    final palette = MyTvPalette.of(context);
    final presentation = _buildShowPresentation(show);
    final isSuspended = SourceHelper.isShowSuspended(show, sources);
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final badge = ShowPayloadHelper.newReleaseBadge(raw);
    final isNew = WatchNowSections.isNewRelease(
      show,
      suspended: isSuspended,
      suspendedSince: SourceHelper.suspendedAtForShow(show, sources),
    );
    final isNewSeason = badge?.type == 'season';
    final badgeLabel = switch (badge) {
      null => null,
      (type: 'season', :final season, count: _) =>
        '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(raw), season ?? 0, long: true)} available',
      (type: 'special', season: _, count: _) => 'New special',
      (type: _, season: _, :final count) =>
        '${count ?? 1} new episode${(count ?? 1) == 1 ? '' : 's'}',
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.accentTint.faded(0.3),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.accentBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            WatchNowPoster(
              url: presentation.posterUrl,
              width: 48,
              height: 64,
              radius: 8,
              placeholderColor: palette.accentBorder,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                              ),
                            ),
                            if (isNew && badgeLabel != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      badgeLabel.toUpperCase(),
                                      style: TextStyle(
                                        color: palette.accent,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    if (isNewSeason)
                                      _SmallBadge(
                                        label: 'NEW SEASON',
                                        background: palette.badge,
                                        foreground: palette.onDanger,
                                        fontSize: 8,
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (isNew)
                        TextButton(
                          onPressed: () => onDismissNewRelease(show),
                          style: TextButton.styleFrom(
                            foregroundColor: isSuspended
                                ? palette.accent
                                : palette.textTertiary,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(0, 24),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text(
                            'DISMISS',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!isNew)
                        _SmallBadge(
                          label:
                              WatchNowSections.isActiveWatching(
                                show,
                                suspended: isSuspended,
                              )
                              ? 'WATCHING'
                              : 'DISMISSED',
                          background: palette.surfaceMuted,
                          foreground: palette.textSecondary,
                          fontSize: 8,
                        )
                      else
                        FilledButton(
                          onPressed: isSuspended
                              ? null
                              : () => onStartWatchingNewRelease(show),
                          style: FilledButton.styleFrom(
                            backgroundColor: palette.accent,
                            foregroundColor: palette.onAccent,
                            disabledBackgroundColor: palette.surfaceStrong,
                            disabledForegroundColor: palette.textTertiary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            minimumSize: const Size(0, 24),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          // Styled on the label, not the button, so it keeps
                          // the theme font.
                          child: const Text(
                            'Start Watching',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (isSuspended)
                        _SmallBadge(
                          label: 'SOURCE SUSPENDED',
                          background: palette.warning.background,
                          foreground: palette.warning.foreground,
                          border: palette.warning.border,
                          fontSize: 8,
                        ),
                      if (show.isArchived)
                        _SmallBadge(
                          label: 'ARCHIVED',
                          background: palette.surfaceMuted,
                          foreground: palette.textSecondary,
                          fontSize: 8,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWatchNowCard(BuildContext context, LocalShow show) {
    final palette = MyTvPalette.of(context);
    final presentation = _buildShowPresentation(show);
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final wantToWatch = show.status == ShowStatus.wantToWatch;
    final suspended = SourceHelper.isShowSuspended(show, sources);
    final canWatch = WatchNowSections.isAvailableNow(
      show,
      suspended: suspended,
    );
    final waiting = WatchNowSections.isWaiting(show, suspended: suspended);
    final caughtUp = ShowPayloadHelper.isCaughtUp(raw);
    final hasAired = ShowPayloadHelper.hasAiredSeasonData(
      ShowPayloadHelper.extractTmdbData(raw),
    );
    final asksCaughtUp = canWatch && !hasAired;
    final upcoming = waiting ? UpcomingRules.text(raw, _today) : null;
    final action = _cardAction(
      show,
      canWatch: canWatch,
      waiting: waiting,
      hasAired: hasAired,
      caughtUp: caughtUp,
    );
    final serviceName = SourceHelper.displaySourceName(show.service, sources);
    final statStyle = TextStyle(
      color: palette.textTertiary,
      fontSize: 9,
      fontWeight: FontWeight.w700,
    );

    return SurfaceCard(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                WatchNowPoster(
                  url: presentation.posterUrl,
                  width: 64,
                  height: 96,
                  radius: 12,
                  placeholderColor: palette.surfaceMuted,
                  placeholderLabel: show.title,
                ),
                if (!caughtUp && _isRecentlyAired(show))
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
                      if (serviceName.isNotEmpty)
                        _SmallBadge(
                          label: serviceName.toUpperCase(),
                          background: palette.surfaceMuted,
                          foreground: palette.textSecondary,
                          fontSize: 8,
                        ),
                      const SizedBox(height: 4),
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
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          // Opens Update Progress, as the Library card's
                          // progress line does. Shifted back by its padding
                          // so the text stays in line with the title.
                          Transform.translate(
                            offset: const Offset(-4, 0),
                            child: Tooltip(
                              message: 'Update Progress',
                              child: InkWell(
                                onTap: () => onUpdateProgress(show),
                                hoverColor: palette.accentTint,
                                borderRadius: BorderRadius.circular(4),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Text(
                                    // A next episode can be known before it
                                    // airs, or only assumed with nothing known
                                    // to have aired.
                                    (caughtUp
                                            ? null
                                            : presentation.upNextLabel) ??
                                        'Last watched: ${ShowPayloadHelper.lastWatchedEpisodeLabel(ShowPayloadHelper.decodeObjectMap(show.rawJson))}',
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
                          // Seasons and remaining wrap together, like the
                          // web's inner stats row.
                          if (asksCaughtUp ||
                              upcoming != null ||
                              presentation.seasonsLabel != null ||
                              presentation.remainingLabel != null ||
                              presentation.specialsLabel != null)
                            Wrap(
                              spacing: 8,
                              children: [
                                if (presentation.seasonsLabel != null)
                                  Text(
                                    presentation.seasonsLabel!.toUpperCase(),
                                    style: statStyle,
                                  ),
                                if (upcoming != null)
                                  Text(
                                    upcoming.toUpperCase(),
                                    style: statStyle,
                                  ),
                                // Nothing says what has aired, so its user
                                // does.
                                if (asksCaughtUp)
                                  InkWell(
                                    onTap: () => onCaughtUp(show),
                                    child: Text(
                                      "I'M CAUGHT UP",
                                      style: statStyle.copyWith(
                                        color: palette.accent,
                                      ),
                                    ),
                                  ),
                                if (presentation.remainingLabel != null)
                                  Text(
                                    '• ${presentation.remainingLabel!.toUpperCase()}',
                                    style: statStyle.copyWith(
                                      color: palette.positive,
                                    ),
                                  ),
                                if (presentation.specialsLabel != null)
                                  InkWell(
                                    onTap: () => onOpenSpecials(show),
                                    child: Text(
                                      presentation.specialsLabel!.toUpperCase(),
                                      style: statStyle,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: action.onPressed == null
                              ? null
                              : () => action.onPressed!(show),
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
                          icon: Icon(action.icon, size: 13),
                          // Styled on the label, not the button, so it keeps the
                          // theme font.
                          label: Text(
                            action.label,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                      if (!show.isArchived)
                        PageIconButton(
                          icon: wantToWatch
                              ? Icons.bookmark
                              : Icons.bookmark_outline,
                          tooltip: wantToWatch
                              ? 'Start Watching'
                              : 'Watch Later',
                          onPressed: () => onWatchLater(show),
                          background: wantToWatch
                              ? palette.accent
                              : palette.surfaceMuted,
                          foreground: wantToWatch
                              ? palette.onAccent
                              : palette.textSecondary,
                          iconSize: 14,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  _ShowPresentation _buildShowPresentation(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);

    // As the web card: the stored season count, and the unwatched aired
    // episodes counted from TMDB data (none without it).
    final totalSeasons = ShowPayloadHelper.asIntValue(raw['totalSeasons']);
    final episodesRemaining = ShowPayloadHelper.remainingCount(raw);

    final nextEpisodeLabel = ShowPayloadHelper.nextEpisodeLabel(raw);
    final upNextLabel = nextEpisodeLabel != null
        ? 'Up Next: $nextEpisodeLabel'
        : null;
    final seasonsLabel = totalSeasons != null && totalSeasons > 0
        ? '$totalSeasons season${totalSeasons == 1 ? '' : 's'}'
        : null;
    final remainingLabel = episodesRemaining > 0
        ? '$episodesRemaining episode${episodesRemaining == 1 ? '' : 's'} remaining'
        : null;

    final posterUrl = ShowPayloadHelper.posterUrl(
      raw,
      posterUrlForPath,
      tmdbSize: ShowPayloadHelper.cardPosterSize,
    );

    return _ShowPresentation(
      specialsLabel: ShowPayloadHelper.cardSpecialsLabel(raw),
      upNextLabel: upNextLabel,
      seasonsLabel: seasonsLabel,
      remainingLabel: remainingLabel,
      posterUrl: posterUrl,
      episodesRemaining: episodesRemaining,
    );
  }

  bool _isRecentlyAired(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final value = ShowPayloadHelper.asStringValue(raw['lastAiredDate']);
    final parsed = value == null ? null : DateTime.tryParse(value);
    if (parsed == null) return false;
    return DateTime.now().difference(parsed).inDays < 7;
  }
}

/// The tabs, styled as the Library's state filter.
class _ViewTabs extends StatelessWidget {
  const _ViewTabs({required this.value, required this.onChanged});

  final WatchNowView value;
  final ValueChanged<WatchNowView> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final option in WatchNowView.values)
            Expanded(
              child: Semantics(
                selected: option == value,
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => onChanged(option),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: option == value ? palette.segmentSelected : null,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: option == value ? palette.shadowSm : null,
                      ),
                      child: Text(
                        option.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          height: 16 / 12,
                          fontWeight: FontWeight.w700,
                          color: option == value
                              ? palette.text
                              : palette.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SmallBadge extends StatelessWidget {
  const _SmallBadge({
    required this.label,
    required this.background,
    required this.foreground,
    this.border,
    this.fontSize = 9,
  });

  final String label;
  final Color background;
  final Color foreground;
  final Color? border;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
        border: border == null ? null : Border.all(color: border!),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: fontSize,
            fontWeight: FontWeight.w900,
            letterSpacing: fontSize * 0.05,
          ),
        ),
      ),
    );
  }
}

/// A pinned Watch Now section header, as the web's sticky headers.
class WatchNowSectionHeader extends StatelessWidget {
  const WatchNowSectionHeader({
    super.key,
    required this.label,
    required this.background,
    required this.border,
    required this.foreground,
    this.countForeground,
    this.showDot = false,
    this.count,
  });

  final String label;
  final Color background;
  final Color border;
  final Color foreground;

  /// The count's text, on a pill of [foreground]. Needed with [count].
  final Color? countForeground;
  final bool showDot;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        border: Border(bottom: BorderSide(color: border)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            if (showDot) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: foreground,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox(width: 8, height: 8),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 2.4,
              ),
            ),
            const Spacer(),
            if (count != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: foreground,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      color: countForeground,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A card's poster, with a placeholder (optionally titled) until it loads.
class WatchNowPoster extends StatelessWidget {
  const WatchNowPoster({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    required this.radius,
    required this.placeholderColor,
    this.placeholderLabel,
  });

  final String? url;
  final double width;
  final double height;
  final double radius;
  final Color placeholderColor;
  final String? placeholderLabel;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: placeholderColor,
      child: placeholderLabel == null
          ? const SizedBox.expand()
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  placeholderLabel!,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MyTvPalette.of(context).textTertiary,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: url == null || url!.isEmpty
            ? placeholder
            : PosterImage(
                url: url!,
                width: width,
                height: height,
                placeholder: placeholder,
                loading: ColoredBox(color: placeholderColor),
              ),
      ),
    );
  }
}

class _ShowPresentation {
  const _ShowPresentation({
    required this.upNextLabel,
    required this.seasonsLabel,
    required this.remainingLabel,
    required this.posterUrl,
    required this.episodesRemaining,
    required this.specialsLabel,
  });

  final String? upNextLabel;
  final String? seasonsLabel;
  final String? remainingLabel;
  final String? posterUrl;
  final int? episodesRemaining;

  /// The unwatched specials the card names (`cardSpecialCount`), or null.
  final String? specialsLabel;
}
