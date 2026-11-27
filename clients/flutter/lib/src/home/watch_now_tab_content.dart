// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/watch_now_sections.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'page_filter_sheet.dart';
import 'page_header.dart';

/// Watch Now, styled after the web `WatchNow` page: an in-page header,
/// pinned "New Releases" and "Available Now" section headers (the web's
/// sticky headers), and the same card treatments. Sizes come from the web
/// Tailwind classes, and colors from [MyTvPalette] roles whose light values
/// are the web's, so the two can be compared directly.
class WatchNowTabContent extends StatelessWidget {
  const WatchNowTabContent({
    super.key,
    required this.shows,
    required this.sources,
    required this.posterUrlForPath,
    required this.onAddShow,
    required this.onStartWatchingNewRelease,
    required this.onDismissNewRelease,
    required this.onMarkShowWatched,
    required this.onUpdateProgress,
    required this.onEditNotes,
    this.profileButton,
    this.filterButton,
    this.onClearFilter,
  });

  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onStartWatchingNewRelease;
  final ValueChanged<LocalShow> onDismissNewRelease;
  final ValueChanged<LocalShow> onMarkShowWatched;
  final ValueChanged<LocalShow> onUpdateProgress;
  final ValueChanged<LocalShow> onEditNotes;
  final Widget? profileButton;

  /// The page filter's header button, beside Add.
  final Widget? filterButton;

  /// Clears the page filter; given while it is on, when an empty list shows
  /// that nothing matches it in place of the page's empty copy.
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    final (:newReleases, availableNow: activeShows) = WatchNowSections.sections(
      shows,
      sources,
    );
    final palette = MyTvPalette.of(context);

    return CustomScrollView(
      slivers: [
        SliverPadding(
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
                  PageAddButton(tooltip: 'Add show', onPressed: onAddShow),
                ],
              ),
            ),
          ),
        ),
        if (newReleases.isNotEmpty)
          SliverMainAxisGroup(
            slivers: [
              PinnedHeaderSliver(
                child: _SectionHeader(
                  label: 'NEW RELEASES',
                  // Blended onto the page first: content scrolls under this
                  // pinned header, and a dark palette's tint is see-through.
                  background: Color.alphaBlend(
                    palette.accentTint,
                    palette.page,
                  ).faded(0.9),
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
        SliverMainAxisGroup(
          slivers: [
            PinnedHeaderSliver(
              child: _SectionHeader(
                label: 'AVAILABLE NOW',
                background: palette.page.faded(0.9),
                border: palette.border.faded(0.5),
                foreground: palette.textTertiary,
              ),
            ),
            if (activeShows.isEmpty && onClearFilter != null)
              SliverToBoxAdapter(
                child: FilterEmptyState(onClear: onClearFilter!),
              )
            else if (activeShows.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    'No shows marked as currently watching.',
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
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
                sliver: SliverList.separated(
                  itemCount: activeShows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 16),
                  itemBuilder: (context, index) =>
                      _buildWatchNowCard(context, activeShows[index]),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildNewReleaseCard(BuildContext context, LocalShow show) {
    final palette = MyTvPalette.of(context);
    final presentation = _buildShowPresentation(show);
    final isSuspended = SourceHelper.isShowSuspended(show, sources);
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final badge = ShowPayloadHelper.newReleaseBadge(raw);
    final isNewSeason = badge?.type == 'season';
    final badgeLabel = switch (badge) {
      null => null,
      (type: 'season', :final season, count: _) =>
        '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(raw), season ?? 0, long: true)} available',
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
            _Poster(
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
                            if (badgeLabel != null)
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
                _Poster(
                  url: presentation.posterUrl,
                  width: 64,
                  height: 96,
                  radius: 12,
                  placeholderColor: palette.surfaceMuted,
                  placeholderLabel: show.title,
                ),
                if (_isRecentlyAired(show))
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
                                    presentation.upNextLabel ??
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
                          if (presentation.seasonsLabel != null ||
                              presentation.remainingLabel != null)
                            Wrap(
                              spacing: 8,
                              children: [
                                if (presentation.seasonsLabel != null)
                                  Text(
                                    presentation.seasonsLabel!.toUpperCase(),
                                    style: statStyle,
                                  ),
                                if (presentation.remainingLabel != null)
                                  Text(
                                    '• ${presentation.remainingLabel!.toUpperCase()}',
                                    style: statStyle.copyWith(
                                      color: palette.positive,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => onMarkShowWatched(show),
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
                      // Styled on the label, not the button, so it keeps the
                      // theme font.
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

  _ShowPresentation _buildShowPresentation(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final tmdbData = ShowPayloadHelper.extractTmdbData(raw);

    // As the web card: the stored season count, and the unwatched aired
    // episodes counted from TMDB data (none without it).
    final totalSeasons = ShowPayloadHelper.asIntValue(raw['totalSeasons']);
    final episodesRemaining = ShowPayloadHelper.estimateEpisodesRemaining(
      tmdbData,
      ShowPayloadHelper.asIntValue(raw['currentSeason']) ?? 1,
      ShowPayloadHelper.asIntValue(raw['currentEpisode']) ?? 0,
    );

    final nextEpisodeLabel = ShowPayloadHelper.nextEpisodeLabel(raw);
    final upNextLabel = nextEpisodeLabel != null
        ? 'Up Next: $nextEpisodeLabel'
        : null;
    final seasonsLabel = totalSeasons != null && totalSeasons > 0
        ? '$totalSeasons season${totalSeasons == 1 ? '' : 's'}'
        : null;
    final remainingLabel = episodesRemaining != null && episodesRemaining > 0
        ? '$episodesRemaining episode${episodesRemaining == 1 ? '' : 's'} remaining'
        : null;

    final posterUrl = ShowPayloadHelper.posterUrl(
      raw,
      posterUrlForPath,
      tmdbSize: ShowPayloadHelper.cardPosterSize,
    );

    return _ShowPresentation(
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

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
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

class _Poster extends StatelessWidget {
  const _Poster({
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
  });

  final String? upNextLabel;
  final String? seasonsLabel;
  final String? remainingLabel;
  final String? posterUrl;
  final int? episodesRemaining;
}
