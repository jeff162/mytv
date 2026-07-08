// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../sources/source_helper.dart';

class LibraryTabContent extends StatelessWidget {
  const LibraryTabContent({
    super.key,
    required this.bucketLabels,
    required this.selectedBucketIndex,
    required this.onBucketSelected,
    required this.visibleShows,
    required this.showsSectionTitle,
    required this.showsEmptyMessage,
    required this.sourcesSectionTitle,
    required this.sourcesEmptyMessage,
    required this.sources,
    required this.onAddShow,
    required this.onEditShow,
    required this.onToggleArchived,
    required this.onDeleteShow,
    required this.onAddSource,
    required this.onEditSource,
    required this.onToggleSourceActive,
    required this.onDeleteSource,
  });

  final List<String> bucketLabels;
  final int selectedBucketIndex;
  final ValueChanged<int> onBucketSelected;
  final List<LocalShow> visibleShows;
  final String showsSectionTitle;
  final String showsEmptyMessage;
  final String sourcesSectionTitle;
  final String sourcesEmptyMessage;
  final List<LocalSource> sources;
  final VoidCallback onAddShow;
  final ValueChanged<LocalShow> onEditShow;
  final ValueChanged<LocalShow> onToggleArchived;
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
              label: Text(bucketLabels[index]),
              selected: selectedBucketIndex == index,
              onSelected: (selected) {
                if (!selected) return;
                onBucketSelected(index);
              },
            );
          }),
        ),
        const SizedBox(height: 12),
        _buildShowSection(context),
        const SizedBox(height: 24),
        _buildSourceSection(context),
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
          ...visibleShows.map(_buildShowCard),
      ],
    );
  }

  Widget _buildShowCard(LocalShow show) {
    final statusLabel = show.status.replaceAll('-', ' ');
    final serviceName = show.service?.trim();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (serviceName != null && serviceName.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFE7EEF8),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  serviceName.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF4B5D73),
                  ),
                ),
              ),
            if (serviceName != null && serviceName.isNotEmpty)
              const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    show.title,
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
                    color: show.isArchived
                        ? const Color(0xFFF2E8E8)
                        : const Color(0xFFE8F4EC),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    show.isArchived ? 'ARCHIVED' : statusLabel.toUpperCase(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: show.isArchived
                          ? const Color(0xFF7A4A4A)
                          : const Color(0xFF2F6F46),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () {
                    onEditShow(show);
                  },
                  child: const Text('Edit'),
                ),
                OutlinedButton(
                  onPressed: () {
                    onToggleArchived(show);
                  },
                  child: Text(show.isArchived ? 'Restore' : 'Archive'),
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
    );
  }

  Widget _buildSourceSection(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                sourcesSectionTitle,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            FilledButton.icon(
              onPressed: onAddSource,
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (sources.isEmpty)
          Text(sourcesEmptyMessage)
        else
          ...sources.map((source) => _buildSourceCard(context, source)),
      ],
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
