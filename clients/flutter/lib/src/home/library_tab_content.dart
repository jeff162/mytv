// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import '../shows/find_on_tmdb_dialog.dart';
import '../shows/just_watch_credit.dart';
import '../shows/library_ordering.dart';
import '../shows/list_controls.dart';
import '../shows/media_type_widgets.dart';
import '../shows/movie_availability.dart';
import '../shows/page_filter.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/show_rating.dart';
import '../shows/show_status.dart';
import '../shows/title_identity.dart';
import '../shows/upcoming.dart';
import '../shows/where_to_watch_dialog.dart';
import '../sources/source_helper.dart';
import 'held_layout_builder.dart';
import 'letter_strip.dart';
import 'list_controls_bar.dart';
import 'movie_watch_list.dart';
import 'page_filter_sheet.dart';
import 'page_header.dart';
import 'scroll_to_top.dart';

/// Library's states, the web's `STATES` in `ShowList.tsx`, which says what
/// each lists. The name is what is remembered.
enum LibraryState {
  all(
    'All',
    SortList.all,
    FilterPage.library,
    subtitle: 'Everything in your library',
    empty: 'Your library is empty.',
  ),
  wantToWatch(
    'Want to Watch',
    SortList.wantToWatch,
    FilterPage.library,
    tab: 'To Watch',
    subtitle: 'What to watch next',
    empty: 'Nothing to watch next. Add a title with +.',
  ),
  watching(
    'Watching',
    SortList.watching,
    FilterPage.libraryShows,
    subtitle: 'Currently watching',
    empty: 'You are not watching any shows.',
  ),
  suspended(
    'Suspended',
    SortList.suspended,
    FilterPage.libraryShows,
    subtitle: 'Temporarily unavailable',
    empty: 'No suspended shows found.',
    emptyIcon: null,
  ),
  archive(
    'Archive',
    SortList.archive,
    FilterPage.library,
    subtitle: 'Completed collection',
    empty: 'Archive is empty.',
    emptyIcon: Icons.archive_outlined,
  );

  const LibraryState(
    this.label,
    this.sortList,
    this.filterPage, {
    this.tab,
    required this.subtitle,
    required this.empty,
    this.emptyIcon = Icons.format_list_bulleted,
  });

  final String label;

  /// The label on the state filter, where "Want to Watch" would not fit a
  /// 360px phone beside the other four.
  final String? tab;
  final SortList sortList;

  /// How the page filter reads this state, outside a search.
  final FilterPage filterPage;
  final String subtitle;
  final String empty;
  final IconData? emptyIcon;

  /// Anything not a state reads as Want to Watch.
  static LibraryState parse(String? stored) =>
      values.where((state) => state.name == stored).firstOrNull ?? wantToWatch;
}

class LibraryTabContent extends StatelessWidget {
  const LibraryTabContent({
    super.key,
    required this.hasSuspendedShows,
    required this.state,
    required this.onStateChanged,
    required this.visibleShows,
    required this.onRefresh,
    required this.controls,
    required this.searchable,
    required this.libraryShows,
    required this.viewKey,
    required this.listKey,
    required this.sources,
    required this.posterUrlForPath,
    required this.onAddShow,
    required this.onUpdateProgress,
    required this.onOpenSpecials,
    required this.onArchiveShow,
    required this.onEditNotes,
    required this.onFindOnTmdb,
    required this.onRestoreShow,
    required this.onStartWatching,
    required this.onWatchLater,
    required this.onAddMovieSource,
    required this.onShareShow,
    required this.onDeleteShow,
    required this.onManageSources,
    required this.shareSelection,
    required this.onCancelShare,
    required this.onShareSelected,
    this.profileButton,
    this.filterButton,
    this.onClearFilter,
  });

  /// The web leaves out Suspended while no show is suspended, unless it is
  /// the open state.
  final bool hasSuspendedShows;

  final LibraryState state;
  final ValueChanged<LibraryState> onStateChanged;

  /// What the open state lists by the rules now.
  final List<LocalShow> visibleShows;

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

  /// Every state's titles by its label, which a search covers whichever is
  /// open.
  final List<HeldSection> searchable;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onUpdateProgress;

  /// Update Progress at the specials, from a card's line naming them.
  final ValueChanged<LocalShow> onOpenSpecials;
  final ValueChanged<LocalShow> onArchiveShow;
  final ValueChanged<LocalShow> onEditNotes;

  /// Find on TMDB, for a title with no TMDB id.
  final ValueChanged<LocalShow> onFindOnTmdb;
  final ValueChanged<LocalShow> onRestoreShow;
  final ValueChanged<LocalShow> onStartWatching;
  final ValueChanged<LocalShow> onWatchLater;

  /// Makes a provider one of the profile's sources, from a movie's provider
  /// list.
  final Future<void> Function(String name) onAddMovieSource;
  final ValueChanged<LocalShow> onShareShow;
  final ValueChanged<LocalShow> onDeleteShow;
  final VoidCallback onManageSources;

  /// Share mode, as on the web: null when off; otherwise the ids of the
  /// shows picked so far. In share mode a card's Share link selects or
  /// deselects it ([onShareShow]) and the header offers Next
  /// ([onShareSelected]).
  final Set<String>? shareSelection;
  final VoidCallback onCancelShare;
  final VoidCallback onShareSelected;
  final Widget? profileButton;

  /// The page filter's header button, beside Add.
  final Widget? filterButton;

  /// Clears the page filter; given while it is on, when an empty list shows
  /// that nothing matches it in place of the page's empty copy.
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    return HeldLayoutBuilder(
      viewKey: '${state.name}|${controls.viewKey}|$viewKey',
      live: [
        for (final (:key, :shows) in _liveGroups())
          (key: key, ids: [for (final show in shows) show.id]),
      ],
      libraryShows: libraryShows,
      builder: _buildPage,
    );
  }

  /// A group has a heading unless it is the whole list, which is any sort
  /// but the standard one.
  bool get _showHeadings =>
      controls.searching || controls.sort == ListSort.standard;

  /// What is listed, in its groups, by the rules.
  List<HeldSection> _liveGroups() {
    if (controls.searching) {
      return [
        for (final (:key, :shows) in searchable)
          (
            key: key,
            shows: LibraryOrdering.sortedByTitle(
              shows.where((show) => matchesSearch(show.title, controls.search)),
            ),
          ),
      ];
    }
    if (controls.sort != ListSort.standard) {
      return [
        (key: 'All', shows: sortTitles(visibleShows, controls.sort, sources)),
      ];
    }
    if (state == LibraryState.suspended) {
      return [
        for (final group in LibraryOrdering.suspendedGroups(
          visibleShows,
          sources,
        ))
          (key: group.name, shows: group.shows),
      ];
    }
    final (:finishedEarly, :completed) = LibraryOrdering.archivedGroups(
      visibleShows,
    );
    return [
      (key: 'Finished Early', shows: finishedEarly),
      (key: 'Completed', shows: completed),
    ];
  }

  Widget _buildPage(BuildContext context, List<HeldSection> groups) {
    final shareSelection = this.shareSelection;
    final palette = MyTvPalette.of(context);
    return LetterStripLayer(
      titles: !controls.searching && controls.sort == ListSort.title
          ? [for (final group in groups) ...group.shows]
          : const [],
      builder: (jumper) => RefreshIndicator(
        onRefresh: onRefresh,
        color: palette.accent,
        backgroundColor: palette.surface,
        // Below the pinned header, which it would otherwise cover.
        edgeOffset: 176,
        child: CustomScrollView(
          slivers: [
            // The web pins the Library header while the list scrolls under it.
            // Solid, unlike the web's see-through and blurred one: a blur is
            // redrawn every frame of a scroll, and without it cards show through.
            ScrollToTop(
              listKey: '${state.name}|${controls.viewKey}|$listKey',
              sliver: PinnedHeaderSliver(
                child: ColoredBox(
                  color: palette.page,
                  child: shareSelection != null
                      ? _ShareModeHeader(
                          selectedCount: shareSelection.length,
                          onCancel: onCancelShare,
                          onNext: onShareSelected,
                        )
                      : Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            spacing: 4,
                            children: [
                              PageHeader(
                                title: 'My Library',
                                subtitle: state.subtitle,
                                leading: profileButton,
                                titleAction: PageIconButton.outlined(
                                  icon: Icons.sensors,
                                  tooltip: 'Manage Sources',
                                  onPressed: onManageSources,
                                ),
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
                              ListControlsBar(
                                controls: controls,
                                sortList: controls.searching
                                    ? null
                                    : state.sortList,
                              ),
                              if (!controls.searching)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: _StateFilter(
                                    value: state,
                                    offered: [
                                      for (final option in LibraryState.values)
                                        if (option != LibraryState.suspended ||
                                            hasSuspendedShows ||
                                            state == option)
                                          option,
                                    ],
                                    onChanged: onStateChanged,
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                shareSelection != null ? 24 : 0,
                16,
                96,
              ),
              sliver: SliverList.list(
                children: groups.isEmpty && controls.searching
                    ? [SearchEmptyState(onClearFilter: onClearFilter)]
                    : groups.isEmpty && onClearFilter != null
                    ? [FilterEmptyState(onClear: onClearFilter!)]
                    : groups.isEmpty
                    ? [_EmptyState(message: state.empty, icon: state.emptyIcon)]
                    : [
                        ..._buildShowGroups(context, groups, jumper),
                        if (groups.any(
                          (group) => group.shows.any(_isUnwatchedMovie),
                        ))
                          const JustWatchCredit(textAlign: TextAlign.center),
                      ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildShowGroups(
    BuildContext context,
    List<HeldSection> groups,
    TitleJumper jumper,
  ) {
    return [
      for (final (:key, :shows) in groups)
        if (!_showHeadings)
          for (final show in shows)
            TitleAnchor(
              key: ValueKey(show.id),
              jumper: jumper,
              id: show.id,
              child: _buildShowCard(context, show),
            )
        else
          _buildGroup(context, key, shows),
    ];
  }

  Widget _buildGroup(
    BuildContext context,
    String title,
    List<LocalShow> groupShows,
  ) {
    // The web marks this header sticky, but its page header is sticky at
    // the same offset and covers it, so on screen it scrolls with the list.
    final palette = MyTvPalette.of(context);
    final rule = ColoredBox(color: palette.borderStrong);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              SizedBox(width: 16, height: 1, child: rule),
              const SizedBox(width: 8),
              Text(
                title.toUpperCase(),
                style: TextStyle(
                  fontSize: 10,
                  height: 1.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: SizedBox(height: 1, child: rule)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final show in groupShows) _buildShowCard(context, show),
      ],
    );
  }

  static bool _isUnwatchedMovie(LocalShow show) =>
      MovieAvailabilityRules.isMovie(show) && !show.isArchived;

  Widget _buildShowCard(BuildContext context, LocalShow show) {
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _LibraryShowCard(
        key: ValueKey(show.id),
        show: show,
        presentation: _LibraryShowPresentation.from(
          show,
          payload,
          sources,
          posterUrlForPath,
        ),
        onUpdateProgress: () => onUpdateProgress(show),
        onOpenSpecials: () => onOpenSpecials(show),
        onNotes: () => onEditNotes(show),
        onFindOnTmdb: ShowPayloadHelper.extractTmdbIdFromShow(show) == null
            ? () => onFindOnTmdb(show)
            : null,
        onArchive: () => onArchiveShow(show),
        onRestore: () => onRestoreShow(show),
        onStartWatching: () => onStartWatching(show),
        onWatchLater: () => onWatchLater(show),
        isSuspended: SourceHelper.isShowSuspended(show, sources),
        hasAired: ShowPayloadHelper.hasAiredSeasonData(
          ShowPayloadHelper.extractTmdbData(payload),
        ),
        onOpenProviders: () => showWhereToWatchDialog(
          context: context,
          heading: 'Where to watch',
          subheading: show.title,
          tmdbData: ShowPayloadHelper.extractTmdbData(payload),
          sources: sources,
          onAddSource: onAddMovieSource,
        ),
        onShare: () => onShareShow(show),
        onDelete: () => onDeleteShow(show),
        shareState: switch (shareSelection) {
          null => _CardShareState.off,
          final selection when selection.contains(show.id) =>
            _CardShareState.selected,
          _ => _CardShareState.selectable,
        },
      ),
    );
  }
}

/// The web's centered empty-list message, with an optional icon tile.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message, this.icon});

  final String message;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
      child: Column(
        children: [
          if (icon != null) ...[
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: palette.surfaceInset,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: palette.border),
              ),
              child: Icon(icon, size: 32, color: palette.textFaint),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontStyle: FontStyle.italic,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

/// The state filter, styled as Watch Now's tabs. Each label has room for its
/// length, because five of equal width do not fit a phone.
class _StateFilter extends StatelessWidget {
  const _StateFilter({
    required this.value,
    required this.offered,
    required this.onChanged,
  });

  final LibraryState value;
  final List<LibraryState> offered;
  final ValueChanged<LibraryState> onChanged;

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
          for (final option in offered)
            Expanded(
              flex: (option.tab ?? option.label).length + 2,
              child: Semantics(
                selected: option == value,
                button: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => onChanged(option),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: option == value ? palette.segmentSelected : null,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: option == value ? palette.shadowSm : null,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          option.tab ?? option.label,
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
            ),
        ],
      ),
    );
  }
}

/// Port of the web `ShowCard` in `ShowList.tsx`: an edge-to-edge poster,
/// a compact text column with inline text actions, and a delete rail on
/// the right that needs a second tap within three seconds to confirm.
class _LibraryShowCard extends StatefulWidget {
  const _LibraryShowCard({
    super.key,
    required this.show,
    required this.presentation,
    required this.onUpdateProgress,
    required this.onOpenSpecials,
    required this.onNotes,
    required this.onFindOnTmdb,
    required this.onArchive,
    required this.onRestore,
    required this.onStartWatching,
    required this.onWatchLater,
    required this.isSuspended,
    required this.hasAired,
    required this.onOpenProviders,
    required this.onShare,
    required this.onDelete,
    required this.shareState,
  });

  final LocalShow show;
  final _LibraryShowPresentation presentation;
  final _CardShareState shareState;
  final VoidCallback onUpdateProgress;

  /// Update Progress at the specials.
  final VoidCallback onOpenSpecials;
  final VoidCallback onNotes;

  /// Null for a title that has a TMDB id.
  final VoidCallback? onFindOnTmdb;
  final VoidCallback onArchive;
  final VoidCallback onRestore;
  final VoidCallback onStartWatching;
  final VoidCallback onWatchLater;
  final bool isSuspended;
  final bool hasAired;
  final VoidCallback onOpenProviders;
  final VoidCallback onShare;
  final VoidCallback onDelete;

  @override
  State<_LibraryShowCard> createState() => _LibraryShowCardState();
}

class _LibraryShowCardState extends State<_LibraryShowCard> {
  static const _confirmWindow = Duration(seconds: 3);

  bool _confirmingDelete = false;
  Timer? _confirmTimer;

  @override
  void dispose() {
    _confirmTimer?.cancel();
    super.dispose();
  }

  void _onDeleteTap() {
    _confirmTimer?.cancel();
    if (_confirmingDelete) {
      setState(() => _confirmingDelete = false);
      widget.onDelete();
      return;
    }
    setState(() => _confirmingDelete = true);
    _confirmTimer = Timer(_confirmWindow, () {
      if (mounted) setState(() => _confirmingDelete = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final show = widget.show;
    final presentation = widget.presentation;
    final wantToWatch = show.status == ShowStatus.wantToWatch;
    // A show said to be caught up with nothing known to have aired says
    // nothing more by itself, so its user says there is more.
    final saidCaughtUp = show.status == ShowStatus.caughtUp && !widget.hasAired;

    final watching = ShowStatus.isWatching(show.status);

    final selected = widget.shareState == _CardShareState.selected;
    final palette = MyTvPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(24),
        // A selected card gets the web's two-pixel indigo ring.
        boxShadow: [
          if (selected) BoxShadow(color: palette.accentBorder, spreadRadius: 2),
          ...palette.shadowSm,
        ],
      ),
      // Drawn over the content so the poster does not cover it, as the
      // web's border surrounds the poster.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: selected ? palette.accentMuted : palette.border,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(23),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildPoster(palette),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // The badges end level with the trash icon, over the
                    // delete rail's column.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 15, 0),
                      child: _buildTitleRow(palette),
                    ),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (presentation.lastWatchedLabel != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        'Last watched: ${presentation.lastWatchedLabel}',
                                        style: TextStyle(
                                          fontSize: 8,
                                          fontWeight: FontWeight.w500,
                                          color: palette.textTertiary,
                                        ),
                                      ),
                                    ),
                                  if (presentation.availabilityLabel != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: _CardButton(
                                        label: 'Watched',
                                        onPressed: widget.onArchive,
                                      ),
                                    )
                                  else if (!show.isArchived &&
                                      (wantToWatch || watching))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          if (wantToWatch || saidCaughtUp)
                                            _CardButton(
                                              label: wantToWatch
                                                  ? 'Start Watching'
                                                  : "There's More",
                                              onPressed: widget.isSuspended
                                                  ? null
                                                  : widget.onStartWatching,
                                            ),
                                          if (watching)
                                            _TextAction(
                                              label: 'Watch Later',
                                              color: palette.textTertiary,
                                              leadingIcon:
                                                  Icons.bookmark_outline,
                                              onTap: widget.onWatchLater,
                                            ),
                                          if (widget.isSuspended && wantToWatch)
                                            Text(
                                              'SOURCE PAUSED',
                                              style: TextStyle(
                                                fontSize: 8,
                                                fontWeight: FontWeight.w900,
                                                color:
                                                    palette.warning.foreground,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  if (show.isArchived &&
                                      presentation.commentsLabel != null)
                                    Container(
                                      margin: const EdgeInsets.only(top: 2),
                                      padding: const EdgeInsets.only(left: 8),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          left: BorderSide(
                                            color: palette.accentBorder,
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        '"${presentation.commentsLabel}"',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontStyle: FontStyle.italic,
                                          color: palette.textSecondary,
                                        ),
                                      ),
                                    ),
                                  // On a line of its own, because a phone has
                                  // no room for it beside the actions.
                                  if (widget.onFindOnTmdb case final onTap?)
                                    FindOnTmdbLink(onTap: onTap),
                                  const SizedBox(height: 4),
                                  _buildActions(palette),
                                ],
                              ),
                            ),
                          ),
                          _buildDeleteRail(palette),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPoster(MyTvPalette palette) {
    final presentation = widget.presentation;
    final url = presentation.posterUrl;
    return SizedBox(
      width: 80,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: palette.surfaceMuted,
            child: const SizedBox.expand(),
          ),
          // Positioned, so the card's height comes from the text column and
          // the poster fills it, like the web's `h-full` image.
          if (url != null && url.isNotEmpty)
            Positioned.fill(
              child: PosterImage(
                url: url,
                width: 80,
                height: double.infinity,
                loading: const SizedBox.shrink(),
                placeholder: const SizedBox.shrink(),
              ),
            ),
          // The web dims every archived poster and shows the rating on it.
          // Both sit on the image, so they keep fixed colors in dark mode.
          if (widget.show.isArchived)
            Positioned.fill(
              child: ColoredBox(
                color: MyTvColors.zinc900.withValues(alpha: 0.4),
                child: Center(
                  child: Wrap(
                    spacing: 2,
                    children: List.generate(
                      presentation.rating,
                      (_) => const Icon(
                        Icons.star_rounded,
                        size: 10,
                        color: MyTvColors.yellow400,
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

  Widget _buildTitleRow(MyTvPalette palette) {
    final show = widget.show;
    final presentation = widget.presentation;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  show.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: FontWeight.w700,
                    fontStyle: FontStyle.italic,
                    letterSpacing: -0.35,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 2),
                // A movie has no position.
                if (MovieAvailabilityRules.isMovie(show))
                  Row(
                    spacing: 6,
                    children: [
                      const MediaTypeBadge(mediaType: MediaType.movie),
                      if (presentation.availabilityLabel case final label?)
                        Flexible(
                          child: Tooltip(
                            message: 'Where to watch',
                            child: InkWell(
                              onTap: widget.onOpenProviders,
                              hoverColor: palette.accentTint,
                              borderRadius: BorderRadius.circular(4),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Text(
                                  label,
                                  style: TextStyle(
                                    fontSize: 10,
                                    height: 1.5,
                                    fontWeight: FontWeight.w900,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      else if (presentation.serviceLabel.isNotEmpty)
                        Flexible(
                          child: Text(
                            'Watched on ${presentation.serviceLabel}'
                                .toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.9,
                              color: palette.textTertiary,
                            ),
                          ),
                        ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 100),
                        child: Text(
                          presentation.serviceLabel.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.9,
                            color: palette.textTertiary,
                          ),
                        ),
                      ),
                      Container(
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: palette.borderStrong,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Tooltip(
                        message: 'Update Progress',
                        child: InkWell(
                          onTap: widget.onUpdateProgress,
                          hoverColor: palette.accentTint,
                          borderRadius: BorderRadius.circular(4),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              presentation.progressLabel,
                              style: TextStyle(
                                fontSize: 10,
                                height: 1.5,
                                fontWeight: FontWeight.w900,
                                color: palette.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (presentation.specialsLabel != null)
                        InkWell(
                          onTap: widget.onOpenSpecials,
                          borderRadius: BorderRadius.circular(4),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              presentation.specialsLabel!,
                              style: TextStyle(
                                fontSize: 10,
                                height: 1.5,
                                fontWeight: FontWeight.w700,
                                color: palette.textTertiary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (presentation.upcomingLabel != null) ...[
              _StatusBadge(presentation.upcomingLabel!, _StatusTone.upcoming),
              const SizedBox(height: 4),
            ],
            _StatusBadge(presentation.statusLabel, presentation.statusTone),
          ],
        ),
      ],
    );
  }

  Widget _buildActions(MyTvPalette palette) {
    final show = widget.show;
    final presentation = widget.presentation;
    return Row(
      children: [
        _TextAction(
          label: 'Notes',
          color: palette.textTertiary,
          // The same pencil that opens Notes on the Watch Now card.
          leadingIcon: Icons.edit_outlined,
          onTap: widget.onNotes,
        ),
        const SizedBox(width: 12),
        // Archive takes what it needs and wraps to two lines on a narrow
        // card, as on the web; Share stays pinned to the right.
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                // A movie's Watched opens the same dialog as Archive.
                child: presentation.availabilityLabel != null
                    ? const SizedBox.shrink()
                    : show.isArchived
                    ? _TextAction(
                        label: 'Unarchive',
                        color: palette.positive,
                        leadingIcon: Icons.restore,
                        onTap: widget.onRestore,
                      )
                    : _TextAction(
                        label: presentation.archiveActionLabel,
                        color: palette.accent,
                        trailingChevron: true,
                        onTap: widget.onArchive,
                      ),
              ),
              const SizedBox(width: 12),
              _TextAction(
                label: switch (widget.shareState) {
                  _CardShareState.off => 'Share',
                  _CardShareState.selectable => 'Select',
                  _CardShareState.selected => 'Selected',
                },
                color: widget.shareState == _CardShareState.selected
                    ? palette.accent
                    : palette.textTertiary,
                leadingIcon: widget.shareState == _CardShareState.selected
                    ? Icons.check
                    : Icons.share_outlined,
                onTap: widget.onShare,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDeleteRail(MyTvPalette palette) {
    final confirming = _confirmingDelete;
    return Tooltip(
      message: confirming ? 'Tap again to delete' : 'Delete from history',
      child: Material(
        color: confirming ? palette.danger : Colors.transparent,
        child: InkWell(
          onTap: _onDeleteTap,
          hoverColor: confirming ? null : palette.dangerTint,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: confirming ? 80 : 48,
            constraints: const BoxConstraints(minHeight: 44),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.delete_outline,
                  size: confirming ? 20 : 18,
                  color: confirming ? palette.onDanger : palette.textFaint,
                ),
                if (confirming)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'CONFIRM',
                      style: TextStyle(
                        fontSize: 8,
                        fontWeight: FontWeight.w900,
                        color: palette.onDanger,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _CardShareState { off, selectable, selected }

/// The header that replaces the page header in share mode, as on the web:
/// cancel, the selection count, and Next to open the Share sheet.
class _ShareModeHeader extends StatelessWidget {
  const _ShareModeHeader({
    required this.selectedCount,
    required this.onCancel,
    required this.onNext,
  });

  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final enabled = selectedCount > 0;
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.borderStrong)),
        boxShadow: palette.shadowSm,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Tooltip(
              message: 'Cancel sharing',
              child: Material(
                color: palette.surfaceStrong,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onCancel,
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.close,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$selectedCount Selected',
                    style: TextStyle(
                      fontSize: 18,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.45,
                      color: palette.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'SHARE MODE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Opacity(
              opacity: enabled ? 1 : .5,
              child: Material(
                color: palette.accent,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: enabled ? onNext : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.share_outlined,
                          size: 16,
                          color: palette.onAccent,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Next',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: palette.onAccent,
                          ),
                        ),
                      ],
                    ),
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

/// The web card's small bold text links ("Review ›", "Share").
class _TextAction extends StatelessWidget {
  const _TextAction({
    required this.label,
    required this.color,
    required this.onTap,
    this.leadingIcon,
    this.trailingChevron = false,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;
  final IconData? leadingIcon;
  final bool trailingChevron;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 10,
      height: 1.5,
      fontWeight: FontWeight.w700,
      color: color,
    );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        // Vertical padding widens the tap target without moving the text.
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingIcon != null) ...[
              Icon(leadingIcon, size: 10, color: color),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: style,
              ),
            ),
            if (trailingChevron) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 10, color: color),
            ],
          ],
        ),
      ),
    );
  }
}

/// The card's filled button: Start Watching, There's More or Watched.
class _CardButton extends StatelessWidget {
  const _CardButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        disabledBackgroundColor: palette.surfaceStrong,
        disabledForegroundColor: palette.textTertiary,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        minimumSize: const Size(0, 24),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Badge colors; `archived` is also the web's neutral fallback for any
/// other stored status.
enum _StatusTone {
  watching,
  caughtUp,
  newContent,
  archived,
  completed,
  upcoming,
}

class _LibraryShowPresentation {
  const _LibraryShowPresentation({
    required this.statusLabel,
    required this.statusTone,
    required this.progressLabel,
    required this.archiveActionLabel,
    required this.serviceLabel,
    required this.rating,
    this.availabilityLabel,
    this.posterUrl,
    this.upcomingLabel,
    this.lastWatchedLabel,
    this.commentsLabel,
    this.specialsLabel,
  });

  final String statusLabel;
  final _StatusTone statusTone;
  final String progressLabel;
  final String archiveActionLabel;
  final String serviceLabel;
  final int rating;

  /// A movie's not yet watched, else null. Such a movie's service says nothing
  /// about it, being where it was watched before it was unarchived: this
  /// line does, pause included.
  final String? availabilityLabel;
  final String? posterUrl;
  final String? upcomingLabel;
  final String? lastWatchedLabel;
  final String? commentsLabel;

  /// The unwatched specials the card names (`cardSpecialCount`), or null.
  final String? specialsLabel;

  factory _LibraryShowPresentation.from(
    LocalShow show,
    Map<String, Object?> payload,
    List<LocalSource> sources,
    String? Function(String? path) posterUrlForPath,
  ) {
    // A paused service only counts episodes that aired after the pause,
    // matching the web card.
    final hasNewContent = ShowPayloadHelper.hasNewContent(
      payload,
      since: SourceHelper.suspendedAtForShow(show, sources),
    );
    final isFullyWatched = ShowPayloadHelper.isFullyWatched(payload);
    final nextEpisodeLabel = ShowPayloadHelper.nextEpisodeLabel(payload);
    final progressLabel = nextEpisodeLabel == null
        ? 'Last watched: ${ShowPayloadHelper.lastWatchedEpisodeLabel(payload)}'
        : 'Up Next: $nextEpisodeLabel';
    final today = MovieAvailabilityRules.todayCalendarDate();
    final upcomingLabel = UpcomingRules.text(payload, today);
    final availabilityLabel = LibraryTabContent._isUnwatchedMovie(show)
        ? movieAvailabilityText(
            MovieAvailabilityRules.availability(
              ShowPayloadHelper.extractTmdbData(payload),
              sources,
              today,
            ).line,
            today,
          )
        : null;
    final posterUrl = ShowPayloadHelper.posterUrl(
      payload,
      posterUrlForPath,
      tmdbSize: ShowPayloadHelper.cardPosterSize,
    );
    final serviceLabel = SourceHelper.displaySourceName(show.service, sources);
    final rating = (ShowPayloadHelper.asIntValue(payload['rating']) ?? 0)
        .clamp(0, maxRating)
        .toInt();
    final commentsLabel = ShowPayloadHelper.asStringValue(payload['comments']);
    final lastWatchedLabel = ShowPayloadHelper.formatDate(
      ShowPayloadHelper.asIntValue(payload['lastWatchedAt']),
    );

    final badge = ShowPayloadHelper.libraryBadgeStatus(
      payload,
      isArchived: show.isArchived,
      status: show.status,
      hasNewContent: hasNewContent,
    );
    final statusLabel = switch (badge) {
      'new' => 'New Episodes',
      _ => badge.replaceAll('-', ' '),
    };
    final statusTone = switch (badge) {
      'new' => _StatusTone.newContent,
      'watching' => _StatusTone.watching,
      'caught-up' => _StatusTone.caughtUp,
      'completed' => _StatusTone.completed,
      _ => _StatusTone.archived,
    };

    return _LibraryShowPresentation(
      statusLabel: statusLabel,
      statusTone: statusTone,
      progressLabel: progressLabel,
      // Names the group archiving will put the show in.
      archiveActionLabel: isFullyWatched
          ? 'Archive Completed'
          : 'Archive Early',
      serviceLabel: serviceLabel,
      rating: rating,
      availabilityLabel: availabilityLabel,
      posterUrl: posterUrl,
      upcomingLabel: upcomingLabel,
      lastWatchedLabel: lastWatchedLabel,
      commentsLabel: commentsLabel,
      specialsLabel: ShowPayloadHelper.cardSpecialsLabel(payload),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.label, this.tone);

  final String label;
  final _StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final MyTvTint(:background, :foreground, :border) = switch (tone) {
      _StatusTone.newContent => palette.statusNew,
      _StatusTone.watching => palette.statusWatching,
      _StatusTone.caughtUp => palette.statusCaughtUp,
      _StatusTone.completed => palette.statusCompleted,
      _StatusTone.archived => palette.statusNeutral,
      _StatusTone.upcoming => palette.statusUpcoming,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: border == null ? null : Border.all(color: border),
      ),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          color: foreground,
        ),
      ),
    );
  }
}
