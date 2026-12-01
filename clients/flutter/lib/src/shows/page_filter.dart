// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../local/local_models.dart';
import 'library_ordering.dart';
import 'show_payload_helper.dart';
import 'title_identity.dart';

/// One filter, set from the page header, that narrows Watch Now, the Library
/// and Recs (see _Page filter_ in docs/architecture.md). Choices within a group widen
/// the list (Sid or Alex); groups narrow each other (Sid and liked). A group
/// that does not apply to a page is ignored there but keeps its setting.
/// The web has the same rules (src/lib/pageFilter.ts), held to the same
/// results by test/fixtures/page-filter.json, so change them together.
///
/// The Library is two pages to the filter: All, Want to Watch, Archive and any
/// search ([library]), which hold movies too and so also read the Type group,
/// and Watching and Suspended ([libraryShows]), which hold only shows.
enum FilterPage { watchNow, library, libraryShows, recs }

enum RatingChoice { liked, ok, notForMe, unrated }

/// The Rating group's choices, in the order the sheet lists them.
const ratingChoices = RatingChoice.values;

class PageFilter {
  const PageFilter({
    this.recommendedBy = const {},
    this.ratings = const {},
    this.suggestToOthers = false,
    this.mediaType,
  });

  static const empty = PageFilter();

  /// Recommender keys (see [recommenderKey]).
  final Set<String> recommendedBy;
  final Set<RatingChoice> ratings;
  final bool suggestToOthers;

  /// The Type group: TV or movies only, or null for both.
  final MediaType? mediaType;

  bool get isOn =>
      recommendedBy.isNotEmpty ||
      ratings.isNotEmpty ||
      suggestToOthers ||
      mediaType != null;

  PageFilter copyWith({
    Set<String>? recommendedBy,
    Set<RatingChoice>? ratings,
    bool? suggestToOthers,
  }) {
    return PageFilter(
      recommendedBy: recommendedBy ?? this.recommendedBy,
      ratings: ratings ?? this.ratings,
      suggestToOthers: suggestToOthers ?? this.suggestToOthers,
      mediaType: mediaType,
    );
  }

  /// The filter with the Type group set to [mediaType], null for both.
  PageFilter withMediaType(MediaType? mediaType) => PageFilter(
    recommendedBy: recommendedBy,
    ratings: ratings,
    suggestToOthers: suggestToOthers,
    mediaType: mediaType,
  );

  /// The filter with the groups [page] reads cleared; the others keep their
  /// setting for the pages that read them.
  PageFilter clearedOn(FilterPage page) {
    final groups = pageFilterGroups(page);
    return PageFilter(
      ratings: groups.rating ? const {} : ratings,
      suggestToOthers: !groups.suggestToOthers && suggestToOthers,
      mediaType: groups.mediaType ? null : mediaType,
    );
  }

  /// The stored form, the same JSON the web keeps.
  String encode() => jsonEncode({
    'recommendedBy': recommendedBy.toList(),
    'ratings': [
      for (final choice in ratingChoices)
        if (ratings.contains(choice)) choice.name,
    ],
    'suggestToOthers': suggestToOthers,
    'mediaType': mediaType?.name,
  });

  /// A filter read back from storage, keeping only what is well formed, so
  /// a value written by another version cannot break the pages.
  static PageFilter decode(String? raw) {
    if (raw == null || raw.isEmpty) return empty;
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return empty;
      final people = value['recommendedBy'];
      final ratings = value['ratings'];
      return PageFilter(
        recommendedBy: people is List ? people.whereType<String>().toSet() : {},
        ratings: ratings is List
            ? {
                for (final choice in ratingChoices)
                  if (ratings.contains(choice.name)) choice,
              }
            : {},
        suggestToOthers: value['suggestToOthers'] == true,
        // readMediaType reads a missing value as TV; here missing is both.
        mediaType: value['mediaType'] == null
            ? null
            : readMediaType(value['mediaType']),
      );
    } on FormatException {
      return empty;
    }
  }
}

/// The groups each page reads. Recommendations have no rating or suggest
/// flag. Type applies only where both kinds are listed: Watch Now has its
/// own Movies tab, and Library Watching and Suspended hold only shows.
({bool recommendedBy, bool rating, bool suggestToOthers, bool mediaType})
pageFilterGroups(FilterPage page) => (
  recommendedBy: true,
  rating: page != FilterPage.recs,
  suggestToOthers: page != FilterPage.recs,
  mediaType: page == FilterPage.library || page == FilterPage.recs,
);

/// Who a recommender row names: the friend when it has one, else the name
/// ignoring case and surrounding spaces, so a name never added as a friend
/// can still be picked.
String recommenderKey({required String? contactId, required String name}) {
  return contactId != null && contactId.isNotEmpty
      ? 'contact:$contactId'
      : 'name:${name.trim().toLowerCase()}';
}

String _rowKey(LocalRecommender row) =>
    recommenderKey(contactId: row.contactId, name: row.name);

typedef RecommenderChoice = ({String key, String name, bool isFriend});

/// The people the Recommended by group offers: everyone who recommended
/// something in the profile, so no choice matches nothing. A name kept as
/// text shows as first written. Alphabetical, a friend before a text name
/// of the same name.
List<RecommenderChoice> recommenderChoices(Iterable<LocalRecommender> rows) {
  final byKey = <String, LocalRecommender>{};
  for (final row in rows) {
    final key = _rowKey(row);
    final seen = byKey[key];
    if (seen == null || row.createdAt < seen.createdAt) byKey[key] = row;
  }
  final choices = [
    for (final MapEntry(:key, value: row) in byKey.entries)
      (key: key, name: row.name.trim(), isFriend: row.contactId != null),
  ];
  choices.sort((a, b) {
    final byName = LibraryOrdering.compareFolded(a.name, b.name);
    if (byName != 0) return byName;
    if (a.isFriend != b.isFriend) return a.isFriend ? -1 : 1;
    return a.key.compareTo(b.key);
  });
  return choices;
}

/// The part of the filter that applies on [page]: groups the page does not
/// read are dropped, and so are people no longer among the choices (a
/// friend deleted, a show removed), so a filter cannot be stuck on a person
/// the sheet no longer lists.
PageFilter effectivePageFilter(
  PageFilter filter,
  FilterPage page,
  Iterable<LocalRecommender> rows,
) {
  final groups = pageFilterGroups(page);
  final known = {for (final row in rows) _rowKey(row)};
  return PageFilter(
    recommendedBy: filter.recommendedBy.where(known.contains).toSet(),
    ratings: groups.rating ? filter.ratings : const {},
    suggestToOthers: groups.suggestToOthers && filter.suggestToOthers,
    mediaType: groups.mediaType ? filter.mediaType : null,
  );
}

RatingChoice? ratingChoice(int? rating) => switch (rating) {
  3 => RatingChoice.liked,
  2 => RatingChoice.ok,
  1 => RatingChoice.notForMe,
  0 || null => RatingChoice.unrated,
  _ => null,
};

Map<String, Set<String>> _keysByParent(
  Iterable<LocalRecommender> rows,
  String parentKind,
) {
  final map = <String, Set<String>>{};
  for (final row in rows) {
    if (row.parentKind != parentKind) continue;
    (map[row.parentId] ??= {}).add(_rowKey(row));
  }
  return map;
}

bool _matchesRecommendedBy(PageFilter filter, Set<String>? keys) =>
    filter.recommendedBy.isEmpty ||
    filter.recommendedBy.any((key) => keys?.contains(key) ?? false);

/// A title without a media type is TV ([ShowPayloadHelper.mediaTypeOf]).
bool _matchesMediaType(PageFilter filter, String? rawJson) =>
    filter.mediaType == null ||
    ShowPayloadHelper.mediaTypeOf(ShowPayloadHelper.decodeObjectMap(rawJson)) ==
        filter.mediaType;

/// The shows that match the filter on Watch Now or the Library, in the
/// order given.
List<LocalShow> filterShows(
  List<LocalShow> shows,
  Iterable<LocalRecommender> rows,
  PageFilter filter,
  FilterPage page,
) {
  assert(page != FilterPage.recs);
  final active = effectivePageFilter(filter, page, rows);
  if (!active.isOn) return shows;
  final keys = _keysByParent(rows, 'show');
  return [
    for (final show in shows)
      if (_showMatches(show, keys[show.id], active)) show,
  ];
}

bool _showMatches(LocalShow show, Set<String>? keys, PageFilter filter) {
  if (!_matchesRecommendedBy(filter, keys)) return false;
  if (!_matchesMediaType(filter, show.rawJson)) return false;
  if (filter.ratings.isEmpty && !filter.suggestToOthers) return true;
  final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
  if (filter.ratings.isNotEmpty) {
    final choice = ratingChoice(
      ShowPayloadHelper.asIntValue(payload['rating']),
    );
    if (choice == null || !filter.ratings.contains(choice)) return false;
  }
  return !filter.suggestToOthers ||
      (ShowPayloadHelper.asBoolValue(payload['suggestToOthers']) ?? false);
}

/// The recommendations that match the filter on Recs, in the order given.
List<LocalRecommendation> filterRecommendations(
  List<LocalRecommendation> recommendations,
  Iterable<LocalRecommender> rows,
  PageFilter filter,
) {
  final active = effectivePageFilter(filter, FilterPage.recs, rows);
  if (!active.isOn) return recommendations;
  final keys = _keysByParent(rows, 'recommendation');
  return [
    for (final rec in recommendations)
      if (_matchesRecommendedBy(active, keys[rec.id]) &&
          _matchesMediaType(active, rec.rawJson))
        rec,
  ];
}
