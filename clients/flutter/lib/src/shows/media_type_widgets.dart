// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../theme/segmented_toggle.dart';
import 'title_identity.dart';

String mediaTypeLabel(MediaType mediaType) => switch (mediaType) {
  MediaType.tv => 'TV',
  MediaType.movie => 'Movie',
};

/// Tells a series from a film of the same name in search results, as the
/// web's `MediaTypeBadge` does.
class MediaTypeBadge extends StatelessWidget {
  const MediaTypeBadge({super.key, required this.mediaType});

  final MediaType mediaType;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final tint = mediaType == MediaType.movie
        ? palette.mediaMovie
        : palette.mediaTv;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint.background,
        borderRadius: BorderRadius.circular(2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          mediaTypeLabel(mediaType).toUpperCase(),
          style: TextStyle(
            color: tint.foreground,
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.9,
          ),
        ),
      ),
    );
  }
}

/// TV or Movie for a title typed in without a TMDB match, where nothing else
/// says which it is, as the web's `MediaTypeChoice`. Picking a search result
/// sets the type instead.
class MediaTypeChoice extends StatelessWidget {
  const MediaTypeChoice({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final MediaType value;
  final ValueChanged<MediaType> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedToggle<MediaType>(
      value: value,
      options: [
        for (final type in MediaType.values) (type, mediaTypeLabel(type)),
      ],
      onChanged: onChanged,
    );
  }
}
