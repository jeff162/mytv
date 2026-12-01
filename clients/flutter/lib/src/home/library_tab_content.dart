// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import '../shows/library_ordering.dart';
import '../shows/list_controls.dart';
import '../shows/media_type_widgets.dart';
import '../shows/movie_availability.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/show_rating.dart';
import '../shows/show_status.dart';
import '../shows/title_identity.dart';
import '../sources/source_helper.dart';
import 'held_layout_builder.dart';
import 'letter_strip.dart';
import 'list_controls_bar.dart';
import 'page_filter_sheet.dart';
import 'page_header.dart';
import 'scroll_to_top.dart';

class LibraryTabContent extends StatelessWidget {
  const LibraryTabContent({
    super.key,
    required this.hasSuspendedShows,
    required this.newCounts,
    required this.selectedBucketIndex,
    required this.filterNewOnly,
    required this.onBucketSelected,
    required this.onToggleNewFilter,
    required this.visibleShows,
    required this.onRefresh,
    required this.controls,
    required this.searchable,
    required this.libraryShows,
    required this.viewKey,
    required this.listKey,
    required this.showsEmptyMessage,
    required this.sources,
    required this.posterUrlForPath,
    required this.onAddShow,
    required this.onUpdateProgress,
    required this.onArchiveShow,
    required this.onEditNotes,
    required this.onRestoreShow,
    required this.onStartWatching,
    required this.onWatchLater,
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

  /// The web hides the Suspended tab while no show is suspended.
  final bool hasSuspendedShows;

  /// New-episode counts for the Active, Suspended and Archive buckets.
  final List<int> newCounts;
  final int selectedBucketIndex;
  final bool filterNewOnly;
  final ValueChanged<int> onBucketSelected;
  final VoidCallback onToggleNewFilter;

  /// What the open bucket lists by the rules now.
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

  /// Every bucket's shows by its label, which a search covers whichever is
  /// open.
  final List<HeldSection> searchable;
  final String showsEmptyMessage;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onUpdateProgress;
  final ValueChanged<LocalShow> onArchiveShow;
  final ValueChanged<LocalShow> onEditNotes;
  final ValueChanged<LocalShow> onRestoreShow;
  final ValueChanged<LocalShow> onStartWatching;
  final ValueChanged<LocalShow> onWatchLater;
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

  static const _bucketLabels = ['Active', 'Suspended', 'Archive'];
  static const _bucketSubtitles = [
    'Currently tracking',
    'Temporarily unavailable',
    'Completed collection',
  ];

  @override
  Widget build(BuildContext context) {
    return HeldLayoutBuilder(
      viewKey:
          '$selectedBucketIndex|$filterNewOnly|${controls.viewKey}|$viewKey',
      live: [
        for (final (:key, :shows) in _liveGroups())
          (key: key, ids: [for (final show in shows) show.id]),
      ],
      libraryShows: libraryShows,
      builder: _buildPage,
    );
  }

  static const _sortLists = [
    SortList.active,
    SortList.suspended,
    SortList.archive,
  ];

  /// A group has a heading unless it is the whole list, which is any sort
  /// but the standard one.
  bool get _showHeadings =>
      controls.searching || controls.sort == ListSort.standard;

  /// What is listed, in its groups, by the rules. A search ignores New only.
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
    if (selectedBucketIndex == 1) {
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
        edgeOffset: 136,
        child: CustomScrollView(
          slivers: [
            // The web pins the Library header while the list scrolls under it.
            // Solid, unlike the web's see-through and blurred one: a blur is
            // redrawn every frame of a scroll, and without it cards show through.
            ScrollToTop(
              listKey:
                  '$selectedBucketIndex|$filterNewOnly|${controls.viewKey}|$listKey',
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
                                subtitle: _bucketSubtitles[selectedBucketIndex],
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
                                    : _sortLists[selectedBucketIndex],
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
            // The web hides the section tabs in share mode.
            if (shareSelection == null && !controls.searching)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                sliver: SliverToBoxAdapter(
                  child: _LibrarySectionTabs(
                    labels: _bucketLabels,
                    visible: [true, hasSuspendedShows, true],
                    newCounts: newCounts,
                    selectedIndex: selectedBucketIndex,
                    filterNewOnly: filterNewOnly,
                    onTap: (index) {
                      if (selectedBucketIndex == index &&
                          newCounts[index] > 0) {
                        onToggleNewFilter();
                      } else {
                        onBucketSelected(index);
                      }
                    },
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                shareSelection != null
                    ? 24
                    : controls.searching
                    ? 8
                    : 0,
                16,
                96,
              ),
              sliver: SliverList.list(
                children: groups.isEmpty && controls.searching
                    ? [SearchEmptyState(onClearFilter: onClearFilter)]
                    : groups.isEmpty && onClearFilter != null
                    ? [FilterEmptyState(onClear: onClearFilter!)]
                    : groups.isEmpty
                    ? [
                        _EmptyState(
                          message: showsEmptyMessage,
                          // The web shows no icon for an empty Suspended tab.
                          icon: switch (selectedBucketIndex) {
                            0 => Icons.format_list_bulleted,
                            2 => Icons.archive_outlined,
                            _ => null,
                          },
                        ),
                      ]
                    : _buildShowGroups(context, groups, jumper),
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
              child: _buildShowCard(show),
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
        ...groupShows.map(_buildShowCard),
      ],
    );
  }

  Widget _buildShowCard(LocalShow show) {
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
        onNotes: () => onEditNotes(show),
        onArchive: () => onArchiveShow(show),
        onRestore: () => onRestoreShow(show),
        onStartWatching: () => onStartWatching(show),
        onWatchLater: () => onWatchLater(show),
        isSuspended: SourceHelper.isShowSuspended(show, sources),
        hasAired: ShowPayloadHelper.hasAiredSeasonData(
          ShowPayloadHelper.extractTmdbData(payload),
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

/// The web's segmented Active / Suspended / Archive control. A bucket with
/// new episodes is tinted emerald and shows a count; tapping the selected
/// bucket again toggles the new-only filter, which turns it solid emerald.
class _LibrarySectionTabs extends StatelessWidget {
  const _LibrarySectionTabs({
    required this.labels,
    required this.visible,
    required this.newCounts,
    required this.selectedIndex,
    required this.filterNewOnly,
    required this.onTap,
  });

  final List<String> labels;
  final List<bool> visible;
  final List<int> newCounts;
  final int selectedIndex;
  final bool filterNewOnly;
  final ValueChanged<int> onTap;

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
          for (var index = 0; index < labels.length; index++)
            if (visible[index]) Expanded(child: _buildTab(palette, index)),
        ],
      ),
    );
  }

  Widget _buildTab(MyTvPalette palette, int index) {
    final selected = index == selectedIndex;
    final newCount = newCounts[index];
    final filtering = selected && filterNewOnly;

    final Color? background;
    final Color foreground;
    if (filtering) {
      background = palette.positive;
      foreground = palette.onPositive;
    } else if (selected) {
      background = palette.segmentSelected;
      foreground = palette.text;
    } else if (newCount > 0) {
      background = palette.positiveTint;
      foreground = palette.positive;
    } else {
      background = null;
      foreground = palette.textSecondary;
    }

    final (Color badgeBackground, Color badgeForeground) = filtering
        ? (palette.onPositive, palette.positive)
        : selected
        ? (palette.accent, palette.onAccent)
        : (palette.positive, palette.onPositive);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => onTap(index),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(8),
            boxShadow: selected ? palette.shadowSm : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  labels[index],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 16 / 12,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
              ),
              if (newCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  width: 16,
                  height: 16,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: badgeBackground,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$newCount',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w900,
                      color: badgeForeground,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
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
    required this.onNotes,
    required this.onArchive,
    required this.onRestore,
    required this.onStartWatching,
    required this.onWatchLater,
    required this.isSuspended,
    required this.hasAired,
    required this.onShare,
    required this.onDelete,
    required this.shareState,
  });

  final LocalShow show;
  final _LibraryShowPresentation presentation;
  final _CardShareState shareState;
  final VoidCallback onUpdateProgress;
  final VoidCallback onNotes;
  final VoidCallback onArchive;
  final VoidCallback onRestore;
  final VoidCallback onStartWatching;
  final VoidCallback onWatchLater;
  final bool isSuspended;
  final bool hasAired;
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
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTitleRow(palette),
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
                      if (!show.isArchived && (wantToWatch || watching))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (wantToWatch || saidCaughtUp)
                                FilledButton(
                                  onPressed: widget.isSuspended
                                      ? null
                                      : widget.onStartWatching,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: palette.accent,
                                    foregroundColor: palette.onAccent,
                                    disabledBackgroundColor:
                                        palette.surfaceStrong,
                                    disabledForegroundColor:
                                        palette.textTertiary,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    minimumSize: const Size(0, 24),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                  child: Text(
                                    wantToWatch
                                        ? 'Start Watching'
                                        : "There's More",
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              if (watching)
                                _TextAction(
                                  label: 'Watch Later',
                                  color: palette.textTertiary,
                                  leadingIcon: Icons.bookmark_outline,
                                  onTap: widget.onWatchLater,
                                ),
                              if (widget.isSuspended && wantToWatch)
                                Text(
                                  'SOURCE PAUSED',
                                  style: TextStyle(
                                    fontSize: 8,
                                    fontWeight: FontWeight.w900,
                                    color: palette.warning.foreground,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (show.isArchived && presentation.commentsLabel != null)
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
                // A movie is only here once watched (in the archive): it
                // has no position, and its service is where it was watched.
                if (MovieAvailabilityRules.isMovie(show))
                  Row(
                    spacing: 6,
                    children: [
                      const MediaTypeBadge(mediaType: MediaType.movie),
                      if (presentation.serviceLabel.isNotEmpty)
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
                child: show.isArchived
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
    this.posterUrl,
    this.upcomingLabel,
    this.lastWatchedLabel,
    this.commentsLabel,
  });

  final String statusLabel;
  final _StatusTone statusTone;
  final String progressLabel;
  final String archiveActionLabel;
  final String serviceLabel;
  final int rating;
  final String? posterUrl;
  final String? upcomingLabel;
  final String? lastWatchedLabel;
  final String? commentsLabel;

  factory _LibraryShowPresentation.from(
    LocalShow show,
    Map<String, Object?> payload,
    List<LocalSource> sources,
    String? Function(String? path) posterUrlForPath,
  ) {
    // A paused service only counts episodes that aired after the pause,
    // matching the web card and this tab's new-episode counts.
    final hasNewContent = ShowPayloadHelper.hasNewContent(
      payload,
      since: SourceHelper.suspendedAtForShow(show, sources),
    );
    final isFullyWatched = ShowPayloadHelper.isFullyWatched(payload);
    final nextEpisodeLabel = ShowPayloadHelper.nextEpisodeLabel(payload);
    final progressLabel = nextEpisodeLabel == null
        ? 'Last watched: ${ShowPayloadHelper.lastWatchedEpisodeLabel(payload)}'
        : 'Up Next: $nextEpisodeLabel';
    final upcoming = ShowPayloadHelper.upcomingSeason(payload);
    final upcomingLabel = upcoming == null
        ? null
        : upcoming.status == 'scheduled' && upcoming.airDate != null
        ? '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(payload), upcoming.seasonNumber)} Coming ${ShowPayloadHelper.formatDate(upcoming.airDate)}'
        : '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(payload), upcoming.seasonNumber)} Announced';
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
      posterUrl: posterUrl,
      upcomingLabel: upcomingLabel,
      lastWatchedLabel: lastWatchedLabel,
      commentsLabel: commentsLabel,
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
