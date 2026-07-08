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
    required this.onMarkShowWatched,
  });

  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onStartWatchingNewRelease;
  final ValueChanged<LocalShow> onMarkShowWatched;

  @override
  Widget build(BuildContext context) {
    final newReleases = shows.where((show) {
      final presentation = _buildShowPresentation(show);
      final hasRemainingContent = (presentation.episodesRemaining ?? 0) > 0;
      final isAvailableNow =
          !show.isArchived &&
          show.status.toLowerCase() == 'watching' &&
          !SourceHelper.isShowSuspended(show, sources);
      return hasRemainingContent && !isAvailableNow;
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

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: _buildShowPoster(presentation.posterUrl),
        title: Text(show.title),
        subtitle: Text(
          [
            if (presentation.remainingLabel != null)
              presentation.remainingLabel!,
            if (serviceName.isNotEmpty) serviceName.toUpperCase(),
            if (isSuspended) 'source suspended',
            if (isArchived) 'archived',
          ].join(' • '),
        ),
        trailing: FilledButton.tonal(
          onPressed: isSuspended
              ? null
              : () {
                  onStartWatchingNewRelease(show);
                },
          child: const Text('Start Watching'),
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
    final isCompleted = show.status.toLowerCase() == 'completed';

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: _buildShowPoster(presentation.posterUrl),
        title: Text(show.title),
        subtitle: Text(
          [
            if (presentation.upNextLabel != null) presentation.upNextLabel!,
            if (presentation.seasonsLabel != null) presentation.seasonsLabel!,
            if (presentation.remainingLabel != null)
              presentation.remainingLabel!,
            if (serviceName.isNotEmpty) serviceName.toUpperCase(),
            if (presentation.upNextLabel == null) show.status,
            if (sourceIsInactive) 'source inactive',
          ].join(' • '),
        ),
        trailing: FilledButton.tonalIcon(
          onPressed: isCompleted
              ? null
              : () {
                  onMarkShowWatched(show);
                },
          icon: Icon(
            isCompleted ? Icons.check_circle : Icons.check_circle_outline,
          ),
          label: Text(isCompleted ? 'Completed' : 'Watched'),
        ),
      ),
    );
  }

  Widget _buildShowPoster(String? posterUrl) {
    if (posterUrl == null || posterUrl.isEmpty) {
      return const CircleAvatar(child: Icon(Icons.movie_outlined));
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        posterUrl,
        width: 46,
        height: 64,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return const SizedBox(
            width: 46,
            height: 64,
            child: ColoredBox(
              color: Color(0xFFDCE7E3),
              child: Icon(Icons.broken_image_outlined),
            ),
          );
        },
      ),
    );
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
        ShowPayloadHelper.asIntValue(raw['episodesRemaining']) ??
        ShowPayloadHelper.asIntValue(raw['remainingEpisodes']) ??
        ShowPayloadHelper.estimateEpisodesRemaining(
          tmdbData,
          currentSeason ?? 1,
          currentEpisode ?? 0,
        );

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
    final tmdbData = ShowPayloadHelper.extractTmdbData(raw);
    final currentSeason =
        ShowPayloadHelper.asIntValue(raw['currentSeason']) ?? 1;
    final currentEpisode =
        ShowPayloadHelper.asIntValue(raw['currentEpisode']) ?? 0;
    final remaining = ShowPayloadHelper.estimateEpisodesRemaining(
      tmdbData,
      currentSeason,
      currentEpisode,
    );
    if (remaining == 0 && ShowPayloadHelper.hasAiredSeasonData(tmdbData)) {
      return false;
    }
    return true;
  }

  int _compareAvailableShows(LocalShow a, LocalShow b) {
    final aPayload = ShowPayloadHelper.decodeObjectMap(a.rawJson);
    final bPayload = ShowPayloadHelper.decodeObjectMap(b.rawJson);
    final aDate = ShowPayloadHelper.sortDate(aPayload, a.updatedAt);
    final bDate = ShowPayloadHelper.sortDate(bPayload, b.updatedAt);
    return bDate.compareTo(aDate);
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
