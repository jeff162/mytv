// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import '../sources/source_helper.dart';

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
  });

  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onStartWatchingNewRelease;
  final ValueChanged<LocalShow> onDismissNewRelease;
  final ValueChanged<LocalShow> onMarkShowWatched;
  final ValueChanged<LocalShow> onUpdateProgress;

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

    return ListView(
      children: [
        const Text(
          'Find something to watch now',
          style: TextStyle(color: Colors.black54),
        ),
        const SizedBox(height: 16),
        if (newReleases.isNotEmpty) ...[
          Row(
            children: [
              Text(
                'NEW RELEASES',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: Colors.black54,
                ),
              ),
              const Spacer(),
              Text(
                '${newReleases.length}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Colors.black45,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...newReleases.map((show) => _buildNewReleaseCard(context, show)),
          const SizedBox(height: 20),
        ],
        Row(
          children: [
            Text(
              'AVAILABLE NOW',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: Colors.black54,
              ),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: onAddShow,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (activeShows.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No active shows yet. Add one from Home or Library.'),
            ),
          )
        else
          ...activeShows.map((show) => _buildWatchNowCard(show)),
      ],
    );
  }

  Widget _buildNewReleaseCard(BuildContext context, LocalShow show) {
    final presentation = _buildShowPresentation(show);
    final isSuspended = SourceHelper.isShowSuspended(show, sources);
    final isArchived = show.isArchived;
    final serviceName = show.service?.trim() ?? '';
    final badge = _newReleaseBadge(show);

    return Card(
      color: const Color(0xFFF4F1FF),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildShowPoster(presentation.posterUrl),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          show.title,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      TextButton(
                        onPressed: () => onDismissNewRelease(show),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          isSuspended ? 'Dismiss' : 'Dismiss',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (badge != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            badge.label,
                            style: const TextStyle(
                              color: Color(0xFF4F46E5),
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (badge.isNewSeason)
                            const _SmallBadge(
                              label: 'NEW SEASON',
                              background: Color(0xFFE74C5B),
                              foreground: Colors.white,
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (serviceName.isNotEmpty)
                        _SmallBadge(
                          label: serviceName.toUpperCase(),
                          background: const Color(0xFFE8E8F4),
                          foreground: const Color(0xFF55506F),
                        ),
                      if (isSuspended)
                        const _SmallBadge(
                          label: 'SOURCE SUSPENDED',
                          background: Color(0xFFFFF3D7),
                          foreground: Color(0xFF8A5B00),
                        ),
                      if (isArchived)
                        const _SmallBadge(
                          label: 'ARCHIVED',
                          background: Color(0xFFE7E7EA),
                          foreground: Color(0xFF55555A),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    onPressed: isSuspended
                        ? null
                        : () {
                            onStartWatchingNewRelease(show);
                          },
                    child: const Text('Start Watching'),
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
    final serviceName = show.service?.trim() ?? '';
    final matchingSource = serviceName.isEmpty
        ? null
        : sources
              .where(
                (source) =>
                    source.name.toLowerCase() == serviceName.toLowerCase(),
              )
              .firstOrNull;
    final sourceIsInactive = matchingSource != null && !matchingSource.isActive;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                _buildShowPoster(presentation.posterUrl, large: true),
                if (_isRecentlyAired(show))
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ColoredBox(
                      color: Color(0xFF4F46E5),
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'NEW',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 8,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (serviceName.isNotEmpty)
                    _SmallBadge(
                      label: serviceName.toUpperCase(),
                      background: const Color(0xFFE7E7EA),
                      foreground: const Color(0xFF55555A),
                    ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          show.title,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Update show progress',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onUpdateProgress(show),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        presentation.upNextLabel ??
                            'Last watched: ${ShowPayloadHelper.lastWatchedEpisodeLabel(ShowPayloadHelper.decodeObjectMap(show.rawJson))}',
                        style: const TextStyle(
                          color: Color(0xFF4F46E5),
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (presentation.seasonsLabel != null)
                        Text(
                          presentation.seasonsLabel!,
                          style: const TextStyle(
                            color: Colors.black45,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      if (presentation.remainingLabel != null)
                        Text(
                          '• ${presentation.remainingLabel!}',
                          style: const TextStyle(
                            color: Color(0xFF078657),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      if (sourceIsInactive)
                        const Text(
                          '• source inactive',
                          style: TextStyle(
                            color: Colors.black45,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () {
                        onMarkShowWatched(show);
                      },
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: const Text('Watched'),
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

  Widget _buildShowPoster(String? posterUrl, {bool large = false}) {
    final width = large ? 64.0 : 48.0;
    final height = large ? 96.0 : 64.0;
    if (posterUrl == null || posterUrl.isEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: const DecoratedBox(
          decoration: BoxDecoration(color: Color(0xFFE7E7EA)),
          child: Icon(Icons.movie_outlined),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        posterUrl,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return SizedBox(
            width: width,
            height: height,
            child: ColoredBox(
              color: const Color(0xFFDCE7E3),
              child: Icon(Icons.broken_image_outlined),
            ),
          );
        },
      ),
    );
  }

  String? _suspendedAtForShow(LocalShow show) {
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
    final remainingLabel = episodesRemaining != null
        ? '$episodesRemaining episode${episodesRemaining == 1 ? '' : 's'} remaining'
        : null;

    final posterUrl =
        ShowPayloadHelper.asStringValue(raw['posterUrl']) ??
        ShowPayloadHelper.asStringValue(raw['poster']) ??
        ShowPayloadHelper.asStringValue(raw['poster_path']) ??
        ShowPayloadHelper.asStringValue(raw['image']) ??
        ShowPayloadHelper.asStringValue(raw['imageUrl']) ??
        posterUrlForPath(
          ShowPayloadHelper.asStringValue(tmdbData?['poster_path']),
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
    final aDate = ShowPayloadHelper.sortDate(aPayload, a.updatedAt);
    final bDate = ShowPayloadHelper.sortDate(bPayload, b.updatedAt);
    return bDate.compareTo(aDate);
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
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 9,
            fontWeight: FontWeight.w800,
          ),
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
