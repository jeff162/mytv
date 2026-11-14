// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Disk cache for library show posters, so a poster downloads once rather
/// than on every app start, and still shows offline.
///
/// - TMDB never changes the image at a given address (a new poster gets a new
///   path), so cached files never go stale and a long stale period is safe.
/// - The object cap evicts least-recently-used posters, which is how
///   archived shows nobody browses age out; nothing tracks show status.
/// - Search-result thumbnails in the add/recommend dialogs are deliberately
///   not cached here: they are throwaway and would evict library posters.
/// - The cache index uses sqflite's global `databaseFactory`. On desktop that
///   is set to FFI by `LocalDatabase`, which always opens before any card can
///   render, because cards come from the local database.
final posterCacheManager = CacheManager(
  Config(
    'mytvPosters',
    stalePeriod: const Duration(days: 365),
    maxNrOfCacheObjects: 400,
  ),
);

/// A cached library poster. [placeholder] is shown when the image cannot be
/// fetched (for example offline with nothing cached yet); [loading], if given,
/// replaces it while a download is in progress so a card does not flash its
/// fallback text before every first load.
class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    required this.placeholder,
    this.loading,
  });

  final String url;
  final double width;
  final double height;
  final Widget placeholder;
  final Widget? loading;

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      imageUrl: url,
      cacheManager: posterCacheManager,
      width: width,
      height: height,
      fit: BoxFit.cover,
      fadeInDuration: const Duration(milliseconds: 150),
      placeholder: (context, url) => loading ?? placeholder,
      errorWidget: (context, url, error) => placeholder,
    );
  }
}
