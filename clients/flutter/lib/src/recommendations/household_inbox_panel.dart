// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/material.dart';

import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../theme/mytv_theme.dart';
import 'household_inbox.dart';

/// The web `RecList` household inbox, shown under the import panel while
/// sends are waiting: who sent what, with Accept and Decline. Colors and
/// sizes come from its Tailwind classes.
class HouseholdInboxPanel extends StatelessWidget {
  const HouseholdInboxPanel({
    super.key,
    required this.items,
    required this.posterUrlForPath,
    required this.onAccept,
    required this.onDecline,
  });

  final List<HouseholdInboxItem> items;
  final String? Function(String? path) posterUrlForPath;
  final ValueChanged<HouseholdInboxItem> onAccept;
  final ValueChanged<HouseholdInboxItem> onDecline;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.green50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.green100),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 8,
              children: [
                const Icon(
                  Icons.people_outline,
                  size: 12,
                  color: MyTvColors.green600,
                ),
                Text(
                  'LOCAL RECOMMENDATIONS (${items.length})',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                    color: MyTvColors.green600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // The web caps the list at 16rem and scrolls inside it.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 256),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    for (final item in items)
                      _InboxItemCard(
                        key: ValueKey(item.id),
                        item: item,
                        posterUrlForPath: posterUrlForPath,
                        onAccept: () => onAccept(item),
                        onDecline: () => onDecline(item),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InboxItemCard extends StatelessWidget {
  const _InboxItemCard({
    super.key,
    required this.item,
    required this.posterUrlForPath,
    required this.onAccept,
    required this.onDecline,
  });

  final HouseholdInboxItem item;
  final String? Function(String? path) posterUrlForPath;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  /// The web's `toLocaleDateString()` in en-US, such as "11/3/2026".
  String get _sentDate {
    final date = DateTime.fromMillisecondsSinceEpoch(item.sentAt);
    return '${date.month}/${date.day}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final extra = item.shows.length - 2;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MyTvColors.zinc200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'From ${item.senderName}',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: MyTvColors.zinc900,
              ),
            ),
            Text(
              _sentDate,
              style: const TextStyle(fontSize: 12, color: MyTvColors.zinc500),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final show in item.shows.take(2))
                  _Chip(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        if (_posterUrl(show.posterUrl) case final url?)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: PosterImage(
                              url: url,
                              width: 24,
                              height: 32,
                              placeholder: const SizedBox(
                                width: 24,
                                height: 32,
                              ),
                            ),
                          ),
                        Flexible(
                          child: Text(
                            show.title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: MyTvColors.zinc900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (extra > 0)
                  _Chip(
                    child: Text(
                      '+$extra more',
                      style: const TextStyle(
                        fontSize: 12,
                        color: MyTvColors.zinc500,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: _InboxButton(
                    label: 'Accept',
                    background: MyTvColors.green600,
                    foreground: Colors.white,
                    onPressed: onAccept,
                  ),
                ),
                Expanded(
                  child: _InboxButton(
                    label: 'Decline',
                    background: MyTvColors.zinc200,
                    foreground: MyTvColors.zinc700,
                    onPressed: onDecline,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String? _posterUrl(String? stored) => ShowPayloadHelper.posterUrl(
    {'posterUrl': stored},
    posterUrlForPath,
    tmdbSize: 'w92',
  );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.zinc50,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: child,
      ),
    );
  }
}

class _InboxButton extends StatelessWidget {
  const _InboxButton({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onPressed,
  });

  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}
