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
    this.offline = false,
    required this.posterUrlForPath,
    required this.onAccept,
    required this.onDecline,
  });

  final List<HouseholdInboxItem> items;

  /// The sends are the copy from the last load, so Accept and Decline wait
  /// for the connection.
  final bool offline;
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
            if (offline) ...[
              const Text(
                "You're offline, household sharing requires a connection.",
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: MyTvColors.green700,
                ),
              ),
              const SizedBox(height: 12),
            ],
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
                        onAccept: offline ? null : () => onAccept(item),
                        onDecline: offline ? null : () => onDecline(item),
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

class _InboxItemCard extends StatefulWidget {
  const _InboxItemCard({
    super.key,
    required this.item,
    required this.posterUrlForPath,
    required this.onAccept,
    required this.onDecline,
  });

  final HouseholdInboxItem item;
  final String? Function(String? path) posterUrlForPath;

  /// Null while offline, which disables the button.
  final VoidCallback? onAccept;
  final VoidCallback? onDecline;

  @override
  State<_InboxItemCard> createState() => _InboxItemCardState();
}

class _InboxItemCardState extends State<_InboxItemCard> {
  /// Shows listed before "+N more".
  static const _preview = 3;

  bool _expanded = false;

  /// The web's `toLocaleDateString()` in en-US, such as "11/3/2026".
  String get _sentDate {
    final date = DateTime.fromMillisecondsSinceEpoch(widget.item.sentAt);
    return '${date.month}/${date.day}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    final shows = widget.item.shows;
    // One row per show, so a long title cannot crowd the others out. All
    // are listed when hiding just one would take as much room as showing
    // it.
    final shown = _expanded || shows.length <= _preview + 1
        ? shows
        : shows.take(_preview).toList();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MyTvColors.zinc200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'From ${widget.item.senderName}',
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
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                for (final show in shown)
                  _Chip(
                    // A show the accept will skip, as on the web.
                    opacity: show.existing == null ? 1 : 0.6,
                    child: Row(
                      spacing: 8,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: switch (_posterUrl(show.posterUrl)) {
                            final url? => PosterImage(
                              url: url,
                              width: 24,
                              height: 32,
                              placeholder: const _PosterPlaceholder(),
                            ),
                            null => const _PosterPlaceholder(),
                          },
                        ),
                        Expanded(
                          child: Text(
                            show.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: MyTvColors.zinc900,
                            ),
                          ),
                        ),
                        if (show.existing case final existing?)
                          ExistingShowBadge(label: existing.label),
                      ],
                    ),
                  ),
                if (shown.length < shows.length)
                  Material(
                    color: MyTvColors.zinc50,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      onTap: () => setState(() => _expanded = true),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Text(
                          '+${shows.length - shown.length} more',
                          style: const TextStyle(
                            fontSize: 12,
                            color: MyTvColors.zinc500,
                          ),
                        ),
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
                    onPressed: widget.onAccept,
                  ),
                ),
                Expanded(
                  child: _InboxButton(
                    label: 'Decline',
                    background: MyTvColors.zinc200,
                    foreground: MyTvColors.zinc700,
                    onPressed: widget.onDecline,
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
    widget.posterUrlForPath,
    tmdbSize: 'w92',
  );
}

/// Holds a show row's poster space when there is no poster, so the titles
/// line up.
class _PosterPlaceholder extends StatelessWidget {
  const _PosterPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 24,
      height: 32,
      child: ColoredBox(color: MyTvColors.zinc200),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.child, this.opacity = 1});

  final Widget child;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: opacity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: MyTvColors.zinc50,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: child,
        ),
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

  /// Null disables the button, dimmed like the web's.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Opacity(opacity: onPressed == null ? 0.5 : 1, child: _material());
  }

  Widget _material() {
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

/// The web's small grey badge for a show the profile already has, on
/// recommendation cards and household sends.
class ExistingShowBadge extends StatelessWidget {
  const ExistingShowBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: MyTvColors.zinc100,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
            color: MyTvColors.zinc500,
          ),
        ),
      ),
    );
  }
}
