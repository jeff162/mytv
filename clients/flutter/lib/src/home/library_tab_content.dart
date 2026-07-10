// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../shows/show_payload_helper.dart';
import '../sources/source_helper.dart';

class LibraryTabContent extends StatelessWidget {
  const LibraryTabContent({
    super.key,
    required this.bucketLabels,
    required this.newCounts,
    required this.selectedBucketIndex,
    required this.filterNewOnly,
    required this.onBucketSelected,
    required this.onToggleNewFilter,
    required this.visibleShows,
    required this.showsSectionTitle,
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
    required this.onRecommendShow,
    required this.onDeleteShow,
    required this.onAddSource,
    required this.onEditSource,
    required this.onToggleSourceActive,
    required this.onDeleteSource,
  });

  final List<String> bucketLabels;
  final List<int> newCounts;
  final int selectedBucketIndex;
  final bool filterNewOnly;
  final ValueChanged<int> onBucketSelected;
  final VoidCallback onToggleNewFilter;
  final List<LocalShow> visibleShows;
  final String showsSectionTitle;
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
  final ValueChanged<LocalShow> onRecommendShow;
  final ValueChanged<LocalShow> onDeleteShow;
  final VoidCallback onAddSource;
  final ValueChanged<LocalSource> onEditSource;
  final ValueChanged<LocalSource> onToggleSourceActive;
  final ValueChanged<LocalSource> onDeleteSource;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: List.generate(bucketLabels.length, (index) {
            return ChoiceChip(
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(bucketLabels[index]),
                  if (newCounts[index] > 0) ...[
                    const SizedBox(width: 6),
                    _NewCountBadge(
                      count: newCounts[index],
                      inverted: selectedBucketIndex == index && filterNewOnly,
                    ),
                  ],
                ],
              ),
              selected: selectedBucketIndex == index,
              onSelected: (selected) {
                if (!selected) return;
                if (selectedBucketIndex == index && newCounts[index] > 0) {
                  onToggleNewFilter();
                } else {
                  onBucketSelected(index);
                }
              },
            );
          }),
        ),
        if (filterNewOnly) ...[
          const SizedBox(height: 8),
          Text(
            'Showing only shows with new episodes.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        _buildShowSection(context),
      ],
    );
  }

  Widget _buildShowSection(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                showsSectionTitle,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              tooltip: 'Manage Sources',
              onPressed: () {
                _showSourceManager(context);
              },
              icon: const Icon(Icons.settings_input_antenna),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: onAddShow,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (visibleShows.isEmpty)
          Text(showsEmptyMessage)
        else
          ..._buildShowGroups(context),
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
    final grouped = <String, List<LocalShow>>{};
    for (final show in visibleShows) {
      final displaySource = SourceHelper.displaySourceName(
        show.service,
        sources,
      );
      final groupName = displaySource.isEmpty ? 'Other' : displaySource;
      grouped.putIfAbsent(groupName, () => <LocalShow>[]).add(show);
    }

    final groupNames = grouped.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final groups = <Widget>[];
    for (final groupName in groupNames) {
      final groupShows = grouped[groupName]!
        ..sort((a, b) {
          final aWatching = a.status == 'watching' ? 0 : 1;
          final bWatching = b.status == 'watching' ? 0 : 1;
          if (aWatching != bWatching) {
            return aWatching.compareTo(bWatching);
          }
          return _compareShowsByTitle(a, b);
        });
      groups.add(_buildGroup(context, groupName, groupShows));
    }
    return groups;
  }

  List<Widget> _buildArchivedGroups(BuildContext context) {
    final finishedEarly =
        visibleShows.where((show) => show.status == 'archived').toList()
          ..sort((a, b) {
            final aTime = _lastWatchedAtMillis(a);
            final bTime = _lastWatchedAtMillis(b);
            return bTime.compareTo(aTime);
          });
    final completed =
        visibleShows.where((show) => show.status == 'completed').toList()
          ..sort(_compareShowsByTitle);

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
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 16, child: Divider()),
                const SizedBox(width: 8),
                Text(
                  title.toUpperCase(),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: const Color(0xFF777A82),
                  ),
                ),
                const SizedBox(width: 8),
                const Expanded(child: Divider()),
              ],
            ),
          ),
          ...groupShows.map(_buildShowCard),
        ],
      ),
    );
  }

  Widget _buildShowCard(LocalShow show) {
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final presentation = _LibraryShowPresentation.from(
      show,
      payload,
      sources,
      posterUrlForPath,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildShowPoster(presentation.posterUrl, show, presentation),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (presentation.serviceLabel.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE7EEF8),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        presentation.serviceLabel.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF4B5D73),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          show.title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _StatusBadge(
                        presentation.statusLabel,
                        presentation.statusTone,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: () {
                          onUpdateProgress(show);
                        },
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(presentation.progressLabel),
                      ),
                      if (presentation.upcomingLabel != null)
                        _StatusBadge(
                          presentation.upcomingLabel!,
                          _StatusTone.upcoming,
                        ),
                    ],
                  ),
                  if (presentation.lastWatchedLabel != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Last watched: ${presentation.lastWatchedLabel}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF8A8D99),
                      ),
                    ),
                  ],
                  if (presentation.commentsLabel != null) ...[
                    const SizedBox(height: 8),
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        border: Border(
                          left: BorderSide(color: Color(0xFFE0DDF7), width: 2),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          '"${presentation.commentsLabel}"',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF6F7280),
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () {
                          onReviewShow(show);
                        },
                        child: Text(
                          presentation.hasReview ? 'Edit Review' : 'Review',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          onRecommendShow(show);
                        },
                        icon: const Icon(Icons.ios_share, size: 16),
                        label: const Text('Recommend'),
                      ),
                      if (show.isArchived)
                        OutlinedButton.icon(
                          onPressed: () {
                            onRestoreShow(show);
                          },
                          icon: const Icon(Icons.restore, size: 16),
                          label: const Text('Unarchive'),
                        )
                      else
                        OutlinedButton(
                          onPressed: () {
                            onArchiveShow(show);
                          },
                          child: Text(presentation.archiveActionLabel),
                        ),
                      FilledButton.tonal(
                        onPressed: () {
                          onDeleteShow(show);
                        },
                        child: const Text('Delete'),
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

  Widget _buildShowPoster(
    String? posterUrl,
    LocalShow show,
    _LibraryShowPresentation presentation,
  ) {
    final poster = posterUrl == null || posterUrl.isEmpty
        ? SizedBox(
            width: 64,
            height: 96,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFE7E7EA),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.movie_outlined),
            ),
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              posterUrl,
              width: 64,
              height: 96,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                return SizedBox(
                  width: 64,
                  height: 96,
                  child: ColoredBox(
                    color: const Color(0xFFDCE7E3),
                    child: Icon(Icons.broken_image_outlined),
                  ),
                );
              },
            ),
          );

    if (!show.isArchived || presentation.rating <= 0) {
      return poster;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        alignment: Alignment.center,
        children: [
          poster,
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black.withAlpha(105)),
            ),
          ),
          Wrap(
            spacing: 1,
            children: List.generate(
              presentation.rating.clamp(0, 5).toInt(),
              (_) => const Icon(
                Icons.star_rounded,
                color: Color(0xFFFACC15),
                size: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static int _lastWatchedAtMillis(LocalShow show) {
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    final value = ShowPayloadHelper.asStringValue(payload['lastWatchedAt']);
    if (value == null) {
      return 0;
    }
    return DateTime.tryParse(value)?.millisecondsSinceEpoch ?? 0;
  }

  static int _compareShowsByTitle(LocalShow a, LocalShow b) {
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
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

class _NewCountBadge extends StatelessWidget {
  const _NewCountBadge({required this.count, required this.inverted});

  final int count;
  final bool inverted;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: inverted ? Colors.white : const Color(0xFF059669),
        shape: BoxShape.circle,
      ),
      child: Text(
        count.toString(),
        style: TextStyle(
          color: inverted ? const Color(0xFF059669) : Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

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
    final hasNewContent = ShowPayloadHelper.hasNewContent(payload);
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
        ? '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(payload), upcoming.seasonNumber)} Coming ${upcoming.airDate}'
        : '${ShowPayloadHelper.seasonLabel(ShowPayloadHelper.extractTmdbData(payload), upcoming.seasonNumber)} Announced';
    final tmdbData = ShowPayloadHelper.extractTmdbData(payload);
    final posterUrl =
        ShowPayloadHelper.asStringValue(payload['posterUrl']) ??
        ShowPayloadHelper.asStringValue(payload['poster']) ??
        ShowPayloadHelper.asStringValue(payload['poster_path']) ??
        ShowPayloadHelper.asStringValue(payload['image']) ??
        ShowPayloadHelper.asStringValue(payload['imageUrl']) ??
        posterUrlForPath(
          ShowPayloadHelper.asStringValue(tmdbData?['poster_path']),
        );
    final serviceLabel = SourceHelper.displaySourceName(show.service, sources);
    final rating = (ShowPayloadHelper.asIntValue(payload['rating']) ?? 0)
        .clamp(0, 5)
        .toInt();
    final commentsLabel = ShowPayloadHelper.asStringValue(payload['comments']);
    final lastWatchedLabel = _formatDate(
      ShowPayloadHelper.asStringValue(payload['lastWatchedAt']),
    );
    final hasReview = rating > 0 || (commentsLabel ?? '').isNotEmpty;

    _LibraryShowPresentation build({
      required String statusLabel,
      required _StatusTone statusTone,
      required String archiveActionLabel,
    }) {
      return _LibraryShowPresentation(
        statusLabel: statusLabel,
        statusTone: statusTone,
        progressLabel: progressLabel,
        archiveActionLabel: archiveActionLabel,
        serviceLabel: serviceLabel,
        hasReview: hasReview,
        rating: rating,
        posterUrl: posterUrl,
        upcomingLabel: upcomingLabel,
        lastWatchedLabel: lastWatchedLabel,
        commentsLabel: commentsLabel,
      );
    }

    if (hasNewContent) {
      return build(
        statusLabel: 'NEW EPISODES',
        statusTone: _StatusTone.newContent,
        archiveActionLabel: isCaughtUp || isFullyWatched
            ? 'Archive Completed'
            : 'Archive Early',
      );
    }
    if (show.isArchived && show.status == 'completed') {
      return build(
        statusLabel: 'COMPLETED',
        statusTone: _StatusTone.completed,
        archiveActionLabel: 'Archive Completed',
      );
    }
    if (show.isArchived) {
      return build(
        statusLabel: 'ARCHIVED',
        statusTone: _StatusTone.archived,
        archiveActionLabel: 'Archive Early',
      );
    }
    if (isCaughtUp) {
      return build(
        statusLabel: 'CAUGHT UP',
        statusTone: _StatusTone.caughtUp,
        archiveActionLabel: isCaughtUp || isFullyWatched
            ? 'Archive Completed'
            : 'Archive Early',
      );
    }

    return build(
      statusLabel: show.status.replaceAll('-', ' ').toUpperCase(),
      statusTone: _StatusTone.watching,
      archiveActionLabel: isCaughtUp || isFullyWatched
          ? 'Archive Completed'
          : 'Archive Early',
    );
  }

  static String? _formatDate(String? value) {
    if (value == null) return null;
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;
    return '${parsed.month}/${parsed.day}/${parsed.year}';
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.label, this.tone);

  final String label;
  final _StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = switch (tone) {
      _StatusTone.newContent => (
        background: const Color(0xFFFFF3D7),
        foreground: const Color(0xFF8A5B00),
      ),
      _StatusTone.caughtUp => (
        background: const Color(0xFFE7EEF8),
        foreground: const Color(0xFF345F9F),
      ),
      _StatusTone.archived => (
        background: const Color(0xFFF2E8E8),
        foreground: const Color(0xFF7A4A4A),
      ),
      _StatusTone.completed => (
        background: const Color(0xFFECE9FF),
        foreground: const Color(0xFF4D3AA3),
      ),
      _StatusTone.upcoming => (
        background: const Color(0xFFF0ECFF),
        foreground: const Color(0xFF5D45A6),
      ),
      _StatusTone.watching => (
        background: const Color(0xFFE8F4EC),
        foreground: const Color(0xFF2F6F46),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: colors.foreground,
        ),
      ),
    );
  }
}
