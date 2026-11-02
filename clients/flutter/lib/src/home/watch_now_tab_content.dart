// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'page_header.dart';

/// Watch Now, styled after the web `WatchNow` page: an in-page header,
/// pinned "New Releases" and "Available Now" section headers (the web's
/// sticky headers), and the same card treatments. Colors and sizes come from
/// the web Tailwind classes via [MyTvColors] so the two can be compared
/// directly.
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
    this.profileButton,
  });

  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onStartWatchingNewRelease;
  final ValueChanged<LocalShow> onDismissNewRelease;
  final ValueChanged<LocalShow> onMarkShowWatched;
  final ValueChanged<LocalShow> onUpdateProgress;
  final Widget? profileButton;

  @override
  Widget build(BuildContext context) {
    final newReleases = shows.where((show) {
      final isAvailableNow =
          !show.isArchived &&
          show.status.toLowerCase() == 'watching' &&
          !SourceHelper.isShowSuspended(show, sources);
      if (isAvailableNow) return false;
      if (show.isArchived && show.status.toLowerCase() == 'archived') {
        return false;
      }

      final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
      final suspendedAt = _suspendedAtForShow(show);
      return ShowPayloadHelper.hasNewContent(raw, since: suspendedAt);
    }).toList();

    final activeShows =
        shows
            .where((show) => !show.isArchived)
            .where((show) => show.status.toLowerCase() == 'watching')
            .where((show) => !SourceHelper.isShowSuspended(show, sources))
            .where(_hasAvailableContent)
            .toList()
          ..sort(_compareAvailableShows);

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverToBoxAdapter(
            child: PageHeader(
              title: 'Watch Now',
              subtitle: 'Find something to watch now',
              leading: profileButton,
              trailing: PageAddButton(
                tooltip: 'Add show',
                onPressed: onAddShow,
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
                  background: MyTvColors.indigo50.withValues(alpha: 0.9),
                  border: MyTvColors.indigo100.withValues(alpha: 0.5),
                  foreground: MyTvColors.indigo600,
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
                background: MyTvColors.zinc50.withValues(alpha: 0.9),
                border: MyTvColors.zinc100.withValues(alpha: 0.5),
                foreground: MyTvColors.zinc400,
              ),
            ),
            if (activeShows.isEmpty)
              const SliverPadding(
                padding: EdgeInsets.symmetric(vertical: 32),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    'No shows marked as currently watching.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontStyle: FontStyle.italic,
                      color: MyTvColors.zinc400,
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
                      _buildWatchNowCard(activeShows[index]),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildNewReleaseCard(BuildContext context, LocalShow show) {
    final presentation = _buildShowPresentation(show);
    final isSuspended = SourceHelper.isShowSuspended(show, sources);
    final badge = _newReleaseBadge(show);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.indigo50.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.indigo100),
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
              placeholderColor: MyTvColors.indigo100,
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
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: MyTvColors.zinc900,
                              ),
                            ),
                            if (badge != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      badge.label.toUpperCase(),
                                      style: const TextStyle(
                                        color: MyTvColors.indigo600,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    if (badge.isNewSeason)
                                      const _SmallBadge(
                                        label: 'NEW SEASON',
                                        background: MyTvColors.red500,
                                        foreground: Colors.white,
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
                              ? MyTvColors.indigo600
                              : MyTvColors.zinc400,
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
                          backgroundColor: MyTvColors.indigo600,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: MyTvColors.zinc200,
                          disabledForegroundColor: MyTvColors.zinc400,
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
                        const _SmallBadge(
                          label: 'SOURCE SUSPENDED',
                          background: MyTvColors.amber50,
                          foreground: MyTvColors.amber600,
                          border: MyTvColors.amber100,
                          fontSize: 8,
                        ),
                      if (show.isArchived)
                        const _SmallBadge(
                          label: 'ARCHIVED',
                          background: MyTvColors.zinc100,
                          foreground: MyTvColors.zinc500,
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

  Widget _buildWatchNowCard(LocalShow show) {
    final presentation = _buildShowPresentation(show);
    final serviceName = SourceHelper.displaySourceName(show.service, sources);
    const statStyle = TextStyle(
      color: MyTvColors.zinc400,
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
                  placeholderColor: MyTvColors.zinc100,
                  placeholderLabel: show.title,
                ),
                if (_isRecentlyAired(show))
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ClipRRect(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(12),
                      ),
                      child: ColoredBox(
                        color: MyTvColors.indigo600,
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            'NEW',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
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
                          background: MyTvColors.zinc100,
                          foreground: MyTvColors.zinc500,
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
                              style: const TextStyle(
                                fontSize: 15,
                                height: 1.25,
                                fontWeight: FontWeight.w700,
                                color: MyTvColors.zinc900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Update show progress',
                            onPressed: () => onUpdateProgress(show),
                            icon: const Icon(Icons.edit_outlined, size: 14),
                            color: MyTvColors.zinc300,
                            hoverColor: MyTvColors.indigo50,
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
                          Text(
                            presentation.upNextLabel ??
                                'Last watched: ${ShowPayloadHelper.lastWatchedEpisodeLabel(ShowPayloadHelper.decodeObjectMap(show.rawJson))}',
                            style: const TextStyle(
                              color: MyTvColors.indigo600,
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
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
                                      color: MyTvColors.emerald600,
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
                        backgroundColor: MyTvColors.zinc900,
                        foregroundColor: Colors.white,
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

  int? _suspendedAtForShow(LocalShow show) {
    final serviceName = show.service?.trim();
    if (serviceName == null || serviceName.isEmpty) return null;
    final source = sources
        .where(
          (source) => source.name.toLowerCase() == serviceName.toLowerCase(),
        )
        .firstOrNull;
    return source?.suspendedAt;
  }

  _ShowPresentation _buildShowPresentation(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final tmdbData = ShowPayloadHelper.extractTmdbData(raw);

    final currentSeason =
        ShowPayloadHelper.asIntValue(raw['currentSeason']) ??
        ShowPayloadHelper.asIntValue(raw['season']) ??
        ShowPayloadHelper.asIntValue(raw['seasonNumber']);
    final currentEpisode =
        ShowPayloadHelper.asIntValue(raw['currentEpisode']) ??
        ShowPayloadHelper.asIntValue(raw['episode']) ??
        ShowPayloadHelper.asIntValue(raw['episodeNumber']);
    final totalSeasons =
        ShowPayloadHelper.asIntValue(raw['totalSeasons']) ??
        ShowPayloadHelper.asIntValue(raw['seasons']) ??
        ShowPayloadHelper.asIntValue(tmdbData?['number_of_seasons']);
    final episodesRemaining =
        ShowPayloadHelper.estimateEpisodesRemaining(
          tmdbData,
          currentSeason ?? 1,
          currentEpisode ?? 0,
        ) ??
        ShowPayloadHelper.asIntValue(raw['episodesRemaining']) ??
        ShowPayloadHelper.asIntValue(raw['remainingEpisodes']);

    final nextEpisodeLabel = ShowPayloadHelper.nextEpisodeLabel(raw);
    final upNextLabel = nextEpisodeLabel != null
        ? 'Up Next: $nextEpisodeLabel'
        : null;
    final seasonsLabel = totalSeasons != null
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

  bool _hasAvailableContent(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    return ShowPayloadHelper.hasAvailableContent(raw);
  }

  _NewReleaseBadge? _newReleaseBadge(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final latest = ShowPayloadHelper.latestAiredEpisode(
      ShowPayloadHelper.extractTmdbData(raw),
    );
    if (latest == null) return null;
    final currentSeason =
        ShowPayloadHelper.asIntValue(raw['currentSeason']) ?? 1;
    final currentEpisode =
        ShowPayloadHelper.asIntValue(raw['currentEpisode']) ?? 0;
    if (latest.season > currentSeason) {
      return _NewReleaseBadge(
        label:
            '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(raw), latest.season, long: true)} available',
        isNewSeason: true,
      );
    }
    final count = latest.episode - currentEpisode;
    if (count > 0) {
      return _NewReleaseBadge(
        label: '$count new episode${count == 1 ? '' : 's'}',
        isNewSeason: false,
      );
    }
    return null;
  }

  bool _isRecentlyAired(LocalShow show) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final value = ShowPayloadHelper.asStringValue(raw['lastAiredDate']);
    final parsed = value == null ? null : DateTime.tryParse(value);
    if (parsed == null) return false;
    return DateTime.now().difference(parsed).inDays < 7;
  }

  int _compareAvailableShows(LocalShow a, LocalShow b) {
    final aPayload = ShowPayloadHelper.decodeObjectMap(a.rawJson);
    final bPayload = ShowPayloadHelper.decodeObjectMap(b.rawJson);
    final aTime = ShowPayloadHelper.sortTimestamp(aPayload, a.updatedAt);
    final bTime = ShowPayloadHelper.sortTimestamp(bPayload, b.updatedAt);
    return bTime.compareTo(aTime);
  }
}

class _NewReleaseBadge {
  const _NewReleaseBadge({required this.label, required this.isNewSeason});

  final String label;
  final bool isNewSeason;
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
    this.showDot = false,
    this.count,
  });

  final String label;
  final Color background;
  final Color border;
  final Color foreground;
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
                    style: const TextStyle(
                      color: Colors.white,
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
                  style: const TextStyle(
                    color: MyTvColors.zinc400,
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
