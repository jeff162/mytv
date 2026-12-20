// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../theme/mytv_theme.dart';
import '../tmdb/tmdb_models.dart';
import 'media_type_widgets.dart';
import 'title_identity.dart';

/// A TMDB search result in Add Title, the Recs form and Find on TMDB, as the
/// web's `TmdbSuggestionRow`.
class TmdbResultRow extends StatelessWidget {
  const TmdbResultRow({
    super.key,
    required this.result,
    required this.onTap,
    this.taken,
    this.small = false,
  });

  final TmdbSearchResult result;

  /// Why it cannot be picked: the profile has it, and this says how.
  final String? taken;

  /// The smaller poster of the Recs form.
  final bool small;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final posterUrl = result.posterUrl;
    final taken = this.taken;
    final palette = MyTvPalette.of(context);
    return Opacity(
      opacity: taken == null ? 1 : 0.6,
      child: InkWell(
        onTap: taken == null ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: small ? 32 : 40,
                  height: small ? 48 : 56,
                  child: ColoredBox(
                    color: palette.surfaceMuted,
                    // Search thumbnails are throwaway, so they skip the
                    // poster cache (see `posterCacheManager`).
                    child: posterUrl == null
                        ? null
                        : Image.network(
                            posterUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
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
                      result.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: palette.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        MediaTypeBadge(mediaType: result.mediaType),
                        if (result.year case final year?) ...[
                          const SizedBox(width: 8),
                          Text(
                            year,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                        if (taken != null) ...[
                          const SizedBox(width: 8),
                          _TakenBadge(label: taken),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TakenBadge extends StatelessWidget {
  const _TakenBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tint = MyTvPalette.of(context).statusCompleted;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint.background,
        borderRadius: BorderRadius.circular(2),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label.toUpperCase(),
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

/// The title a search result is, with its poster and description, for the
/// user to check before saving.
class TmdbTitleSummary extends StatelessWidget {
  const TmdbTitleSummary({
    super.key,
    required this.title,
    required this.mediaType,
    required this.year,
    required this.overview,
    required this.posterUrl,
  });

  final String title;
  final MediaType mediaType;
  final String? year;
  final String? overview;
  final String? posterUrl;

  @override
  Widget build(BuildContext context) {
    final poster = posterUrl;
    final description = overview == null || overview!.trim().isEmpty
        ? 'No description available.'
        : overview!;
    final palette = MyTvPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceInset,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 56,
              height: 80,
              child: ColoredBox(
                color: palette.surfaceStrong,
                child: poster == null
                    ? null
                    : Image.network(
                        poster,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    MediaTypeBadge(mediaType: mediaType),
                    if (year case final year?) ...[
                      const SizedBox(width: 8),
                      Text(
                        year,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontStyle: FontStyle.italic,
                    height: 1.25,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
