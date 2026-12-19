// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Which copy of a title's TMDB details is kept, and when one is fetched
// again. Pure. The server's `server/titleFreshness.ts` has the same rules;
// `test/fixtures/title-freshness.json` holds both.
//
// - The newest fetch wins (`fetchedAt`). Details of unknown age replace
//   nothing, and only fill in a title that has none.
// - Where a title streams depends on the watch region, which the server and
//   each device set for themselves. A holder that asks TMDB itself keeps
//   copies for its own region. One without a TMDB key has no other way to
//   learn of new episodes, so it takes the newest from any region.

/// How old details may be before opening the app fetches them again.
const maxTitleAge = Duration(hours: 20);

/// Settings' Refresh fetches everything but titles fetched this recently.
const justFetchedAge = Duration(minutes: 5);

/// What is known of one side's copy of a title without reading its details.
class TitleCopy {
  const TitleCopy({
    required this.hasDetails,
    required this.hasPoster,
    this.watchRegion,
    this.fetchedAt,
  });

  final bool hasDetails;
  final bool hasPoster;
  final String? watchRegion;
  final int? fetchedAt;
}

/// The server or a device, as a keeper of titles.
class TitleHolder {
  const TitleHolder({required this.watchRegion, required this.asksTmdb});

  final String watchRegion;

  /// Whether it has a TMDB key.
  final bool asksTmdb;
}

/// Whether [holder], which has [held], takes [offered] in its place.
bool isNewerCopy(TitleCopy offered, TitleCopy? held, TitleHolder holder) {
  if (!offered.hasDetails) {
    return offered.hasPoster &&
        !(held?.hasDetails ?? false) &&
        !(held?.hasPoster ?? false);
  }
  if (held == null || !held.hasDetails) return true;
  if (holder.asksTmdb) {
    if (offered.watchRegion != holder.watchRegion) return false;
    if (held.watchRegion != holder.watchRegion) return true;
  }
  final offeredAt = offered.fetchedAt;
  final heldAt = held.fetchedAt;
  return offeredAt != null && (heldAt == null || offeredAt > heldAt);
}

/// Whether a title's details are to be fetched again: [maxAge] old, of
/// unknown age, for another region, or missing. One dated that far ahead was
/// stamped by a wrong clock, and counts as old.
bool isOutOfDate(
  TitleCopy title, {
  required String watchRegion,
  required Duration maxAge,
  required int now,
}) {
  final fetchedAt = title.fetchedAt;
  return !title.hasDetails ||
      fetchedAt == null ||
      title.watchRegion != watchRegion ||
      (now - fetchedAt).abs() >= maxAge.inMilliseconds;
}
