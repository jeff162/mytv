// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import '../shows/library_ordering.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../sources/source_helper.dart';
import 'page_header.dart';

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
    required this.showsEmptyMessage,
    required this.sourcesSectionTitle,
    required this.sourcesEmptyMessage,
    required this.sources,
    required this.posterUrlForPath,
    required this.onAddShow,
    required this.onUpdateProgress,
    required this.onArchiveShow,
    required this.onReviewShow,
    required this.onRestoreShow,
    required this.onShareShow,
    required this.onDeleteShow,
    required this.onAddSource,
    required this.onEditSource,
    required this.onToggleSourceActive,
    required this.onDeleteSource,
    required this.shareSelection,
    required this.onCancelShare,
    required this.onShareSelected,
    this.profileButton,
  });

  /// The web hides the Suspended tab while no show is suspended.
  final bool hasSuspendedShows;

  /// New-episode counts for the Active, Suspended and Archive buckets.
  final List<int> newCounts;
  final int selectedBucketIndex;
  final bool filterNewOnly;
  final ValueChanged<int> onBucketSelected;
  final VoidCallback onToggleNewFilter;
  final List<LocalShow> visibleShows;
  final String showsEmptyMessage;
  final String sourcesSectionTitle;
  final String sourcesEmptyMessage;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onUpdateProgress;
  final ValueChanged<LocalShow> onArchiveShow;
  final ValueChanged<LocalShow> onReviewShow;
  final ValueChanged<LocalShow> onRestoreShow;
  final ValueChanged<LocalShow> onShareShow;
  final ValueChanged<LocalShow> onDeleteShow;
  final VoidCallback onAddSource;
  final ValueChanged<LocalSource> onEditSource;
  final ValueChanged<LocalSource> onToggleSourceActive;
  final ValueChanged<LocalSource> onDeleteSource;

  /// Share mode, as on the web: null when off; otherwise the ids of the
  /// shows picked so far. In share mode a card's Share link selects or
  /// deselects it ([onShareShow]) and the header offers Next
  /// ([onShareSelected]).
  final Set<String>? shareSelection;
  final VoidCallback onCancelShare;
  final VoidCallback onShareSelected;
  final Widget? profileButton;

  static const _bucketLabels = ['Active', 'Suspended', 'Archive'];
  static const _bucketSubtitles = [
    'Currently tracking',
    'Temporarily unavailable',
    'Completed collection',
  ];

  @override
  Widget build(BuildContext context) {
    final shareSelection = this.shareSelection;
    return CustomScrollView(
      slivers: [
        // The web pins the Library header while the list scrolls under it.
        PinnedHeaderSliver(
          child: ColoredBox(
            color: MyTvColors.zinc50.withValues(alpha: 0.9),
            child: shareSelection != null
                ? _ShareModeHeader(
                    selectedCount: shareSelection.length,
                    onCancel: onCancelShare,
                    onNext: onShareSelected,
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: PageHeader(
                      title: 'My Library',
                      subtitle: _bucketSubtitles[selectedBucketIndex],
                      leading: profileButton,
                      titleAction: _ManageSourcesButton(
                        onPressed: () => _showSourceManager(context),
                      ),
                      trailing: PageAddButton(
                        tooltip: 'Add show',
                        onPressed: onAddShow,
                      ),
                    ),
                  ),
          ),
        ),
        // The web hides the section tabs in share mode.
        if (shareSelection == null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            sliver: SliverToBoxAdapter(
              child: _LibrarySectionTabs(
                labels: _bucketLabels,
                visible: [true, hasSuspendedShows, true],
                newCounts: newCounts,
                selectedIndex: selectedBucketIndex,
                filterNewOnly: filterNewOnly,
                onTap: (index) {
                  if (selectedBucketIndex == index && newCounts[index] > 0) {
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
            shareSelection == null ? 0 : 24,
            16,
            96,
          ),
          sliver: SliverList.list(
            children: visibleShows.isEmpty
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
                : _buildShowGroups(context),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildShowGroups(BuildContext context) {
    if (selectedBucketIndex == 1) {
      return _buildSuspendedGroups(context);
    }
    if (selectedBucketIndex == 2) {
      return _buildArchivedGroups(context);
    }
    return visibleShows.map(_buildShowCard).toList();
  }

  List<Widget> _buildSuspendedGroups(BuildContext context) {
    return [
      for (final group in LibraryOrdering.suspendedGroups(
        visibleShows,
        sources,
      ))
        _buildGroup(context, group.name, group.shows),
    ];
  }

  List<Widget> _buildArchivedGroups(BuildContext context) {
    final (:finishedEarly, :completed) = LibraryOrdering.archivedGroups(
      visibleShows,
    );
    return [
      if (finishedEarly.isNotEmpty)
        _buildGroup(context, 'Finished Early', finishedEarly),
      if (completed.isNotEmpty) _buildGroup(context, 'Completed', completed),
    ];
  }

  Widget _buildGroup(
    BuildContext context,
    String title,
    List<LocalShow> groupShows,
  ) {
    // The web marks this header sticky, but its page header is sticky at
    // the same offset and covers it, so on screen it scrolls with the list.
    const rule = ColoredBox(color: MyTvColors.zinc200);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              const SizedBox(width: 16, height: 1, child: rule),
              const SizedBox(width: 8),
              Text(
                title.toUpperCase(),
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1,
                  color: MyTvColors.zinc500,
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(child: SizedBox(height: 1, child: rule)),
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
        onReview: () => onReviewShow(show),
        onArchive: () => onArchiveShow(show),
        onRestore: () => onRestoreShow(show),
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

  Future<void> _showSourceManager(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Row(
            children: [
              Expanded(child: Text(sourcesSectionTitle)),
              IconButton(
                tooltip: 'Add Source',
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  onAddSource();
                },
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: sources.isEmpty
                ? Text(sourcesEmptyMessage)
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: sources
                          .map(
                            (source) => _buildSourceCard(dialogContext, source),
                          )
                          .toList(),
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSourceCard(BuildContext context, LocalSource source) {
    final subtitle = SourceHelper.buildSubtitle(source);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFE7EEF8),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                source.type.toUpperCase(),
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF4B5D73),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    source.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: source.isActive
                        ? const Color(0xFFE8F4EC)
                        : const Color(0xFFF2E8E8),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    source.isActive ? 'ACTIVE' : 'INACTIVE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: source.isActive
                          ? const Color(0xFF2F6F46)
                          : const Color(0xFF7A4A4A),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () {
                    onEditSource(source);
                  },
                  child: const Text('Edit'),
                ),
                OutlinedButton(
                  onPressed: () {
                    onToggleSourceActive(source);
                  },
                  child: Text(source.isActive ? 'Disable' : 'Enable'),
                ),
                FilledButton.tonal(
                  onPressed: () {
                    onDeleteSource(source);
                  },
                  child: const Text('Delete'),
                ),
              ],
            ),
          ],
        ),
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
      child: Column(
        children: [
          if (icon != null) ...[
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: MyTvColors.zinc50,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: MyTvColors.zinc100),
              ),
              child: Icon(icon, size: 32, color: MyTvColors.zinc300),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontStyle: FontStyle.italic,
              color: MyTvColors.zinc400,
            ),
          ),
        ],
      ),
    );
  }
}

/// The web's small white Manage Sources button beside the Library title.
class _ManageSourcesButton extends StatelessWidget {
  const _ManageSourcesButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Manage Sources',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: MyTvColors.zinc100),
          boxShadow: myTvShadowSm,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.sensors, size: 14, color: MyTvColors.zinc400),
            ),
          ),
        ),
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
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: MyTvColors.zinc100,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (var index = 0; index < labels.length; index++)
            if (visible[index]) Expanded(child: _buildTab(index)),
        ],
      ),
    );
  }

  Widget _buildTab(int index) {
    final selected = index == selectedIndex;
    final newCount = newCounts[index];
    final filtering = selected && filterNewOnly;

    final Color? background;
    final Color foreground;
    if (filtering) {
      background = MyTvColors.emerald600;
      foreground = Colors.white;
    } else if (selected) {
      background = Colors.white;
      foreground = MyTvColors.zinc900;
    } else if (newCount > 0) {
      background = MyTvColors.emerald50;
      foreground = MyTvColors.emerald600;
    } else {
      background = null;
      foreground = MyTvColors.zinc500;
    }

    final (Color badgeBackground, Color badgeForeground) = filtering
        ? (Colors.white, MyTvColors.emerald600)
        : selected
        ? (MyTvColors.indigo600, Colors.white)
        : (MyTvColors.emerald600, Colors.white);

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
            boxShadow: selected ? myTvShadowSm : null,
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
    required this.onReview,
    required this.onArchive,
    required this.onRestore,
    required this.onShare,
    required this.onDelete,
    required this.shareState,
  });

  final LocalShow show;
  final _LibraryShowPresentation presentation;
  final _CardShareState shareState;
  final VoidCallback onUpdateProgress;
  final VoidCallback onReview;
  final VoidCallback onArchive;
  final VoidCallback onRestore;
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

    final selected = widget.shareState == _CardShareState.selected;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        // A selected card gets the web's two-pixel indigo ring.
        boxShadow: [
          if (selected)
            const BoxShadow(color: MyTvColors.indigo100, spreadRadius: 2),
          ...myTvShadowSm,
        ],
      ),
      // Drawn over the content so the poster does not cover it, as the
      // web's border surrounds the poster.
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: selected ? MyTvColors.indigo400 : MyTvColors.zinc100,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(23),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildPoster(),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTitleRow(),
                      if (presentation.lastWatchedLabel != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Last watched: ${presentation.lastWatchedLabel}',
                            style: const TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.w500,
                              color: MyTvColors.zinc400,
                            ),
                          ),
                        ),
                      if (show.isArchived && presentation.commentsLabel != null)
                        Container(
                          margin: const EdgeInsets.only(top: 2),
                          padding: const EdgeInsets.only(left: 8),
                          decoration: const BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                color: MyTvColors.indigo100,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            '"${presentation.commentsLabel}"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontStyle: FontStyle.italic,
                              color: MyTvColors.zinc500,
                            ),
                          ),
                        ),
                      const SizedBox(height: 4),
                      _buildActions(),
                    ],
                  ),
                ),
              ),
              _buildDeleteRail(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPoster() {
    final presentation = widget.presentation;
    final url = presentation.posterUrl;
    return SizedBox(
      width: 80,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: MyTvColors.zinc100, child: SizedBox.expand()),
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

  Widget _buildTitleRow() {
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
                  style: const TextStyle(
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: FontWeight.w700,
                    fontStyle: FontStyle.italic,
                    letterSpacing: -0.35,
                    color: MyTvColors.zinc900,
                  ),
                ),
                const SizedBox(height: 2),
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
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.9,
                          color: MyTvColors.zinc400,
                        ),
                      ),
                    ),
                    Container(
                      width: 4,
                      height: 4,
                      decoration: const BoxDecoration(
                        color: MyTvColors.zinc200,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Tooltip(
                      message: 'Update Progress',
                      child: InkWell(
                        onTap: widget.onUpdateProgress,
                        hoverColor: MyTvColors.indigo50,
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            presentation.progressLabel,
                            style: const TextStyle(
                              fontSize: 10,
                              height: 1.5,
                              fontWeight: FontWeight.w900,
                              color: MyTvColors.indigo600,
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

  Widget _buildActions() {
    final show = widget.show;
    final presentation = widget.presentation;
    return Row(
      children: [
        _TextAction(
          label: presentation.hasReview ? 'Edit Review' : 'Review',
          color: MyTvColors.zinc400,
          trailingChevron: true,
          onTap: widget.onReview,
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
                        color: MyTvColors.emerald600,
                        leadingIcon: Icons.restore,
                        onTap: widget.onRestore,
                      )
                    : _TextAction(
                        label: presentation.archiveActionLabel,
                        color: MyTvColors.indigo600,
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
                    ? MyTvColors.indigo600
                    : MyTvColors.zinc400,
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

  Widget _buildDeleteRail() {
    final confirming = _confirmingDelete;
    return Tooltip(
      message: confirming ? 'Tap again to delete' : 'Delete from history',
      child: Material(
        color: confirming ? MyTvColors.red600 : Colors.transparent,
        child: InkWell(
          onTap: _onDeleteTap,
          hoverColor: confirming ? null : MyTvColors.red50,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: confirming ? 80 : 48,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.delete_outline,
                  size: confirming ? 20 : 18,
                  color: confirming ? Colors.white : MyTvColors.zinc300,
                ),
                if (confirming)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'CONFIRM',
                      style: TextStyle(
                        fontSize: 8,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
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
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: MyTvColors.zinc200)),
        boxShadow: myTvShadowSm,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Tooltip(
              message: 'Cancel sharing',
              child: Material(
                color: MyTvColors.zinc200,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onCancel,
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.close,
                      size: 18,
                      color: MyTvColors.zinc500,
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
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.45,
                      color: MyTvColors.zinc900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'SHARE MODE',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                      color: MyTvColors.zinc500,
                    ),
                  ),
                ],
              ),
            ),
            Opacity(
              opacity: enabled ? 1 : .5,
              child: Material(
                color: MyTvColors.indigo600,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: enabled ? onNext : null,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.share_outlined,
                          size: 16,
                          color: Colors.white,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Next',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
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
    required this.hasReview,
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
  final bool hasReview;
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
    final isCaughtUp = ShowPayloadHelper.isCaughtUp(payload);
    final isFullyWatched = ShowPayloadHelper.isFullyWatched(payload);
    final nextEpisodeLabel = ShowPayloadHelper.nextEpisodeLabel(payload);
    final progressLabel = nextEpisodeLabel == null
        ? 'Last watched: ${ShowPayloadHelper.lastWatchedEpisodeLabel(payload)}'
        : 'Up Next: $nextEpisodeLabel';
    final upcoming = ShowPayloadHelper.upcomingSeason(payload);
    final upcomingLabel = upcoming == null
        ? null
        : upcoming.status == 'scheduled' && upcoming.airDate != null
        ? '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(payload), upcoming.seasonNumber)} Coming ${_formatDate(upcoming.airDate)}'
        : '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(payload), upcoming.seasonNumber)} Announced';
    final posterUrl = ShowPayloadHelper.posterUrl(
      payload,
      posterUrlForPath,
      tmdbSize: ShowPayloadHelper.cardPosterSize,
    );
    final serviceLabel = SourceHelper.displaySourceName(show.service, sources);
    final rating = (ShowPayloadHelper.asIntValue(payload['rating']) ?? 0)
        .clamp(0, 5)
        .toInt();
    final commentsLabel = ShowPayloadHelper.asStringValue(payload['comments']);
    final lastWatchedLabel = _formatDate(
      ShowPayloadHelper.asIntValue(payload['lastWatchedAt']),
    );
    final hasReview = rating > 0 || (commentsLabel ?? '').isNotEmpty;

    final badge = ShowPayloadHelper.libraryBadgeStatus(
      payload,
      isArchived: show.isArchived,
      status: show.status,
      hasNewContent: hasNewContent,
    );
    final statusLabel = switch (badge) {
      'new' => 'New Episodes',
      _ => badge.replaceFirst('-', ' '),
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
      archiveActionLabel: isCaughtUp || isFullyWatched
          ? 'Archive Completed'
          : 'Archive Early',
      serviceLabel: serviceLabel,
      hasReview: hasReview,
      rating: rating,
      posterUrl: posterUrl,
      upcomingLabel: upcomingLabel,
      lastWatchedLabel: lastWatchedLabel,
      commentsLabel: commentsLabel,
    );
  }

  static const _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// Formats like the web `formatDate` ("May 2, 2026"). An epoch-millisecond
  /// instant shows its local date, so a late-evening watch keeps its local
  /// day; a calendar date string such as a season air date is shown as
  /// written.
  static String? _formatDate(Object? value) {
    final date = switch (value) {
      int ms => DateTime.fromMillisecondsSinceEpoch(ms),
      String text => DateTime.tryParse(text),
      _ => null,
    };
    if (date == null) return null;
    return '${_monthNames[date.month - 1]} ${date.day}, ${date.year}';
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.label, this.tone);

  final String label;
  final _StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final (Color background, Color foreground, Color? border) = switch (tone) {
      _StatusTone.newContent => (
        MyTvColors.amber100,
        MyTvColors.amber700,
        null,
      ),
      _StatusTone.watching => (MyTvColors.green100, MyTvColors.green700, null),
      _StatusTone.caughtUp => (MyTvColors.blue100, MyTvColors.blue700, null),
      _StatusTone.completed => (
        MyTvColors.indigo100,
        MyTvColors.indigo700,
        null,
      ),
      _StatusTone.archived => (MyTvColors.zinc100, MyTvColors.zinc700, null),
      _StatusTone.upcoming => (
        MyTvColors.indigo100.withValues(alpha: 0.5),
        MyTvColors.indigo700,
        MyTvColors.indigo200,
      ),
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
