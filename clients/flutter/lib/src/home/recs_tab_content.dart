// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../contacts/friend_network_sheet.dart';
import '../local/local_models.dart';
import '../recommendations/add_recommendation_form.dart';
import '../recommendations/household_inbox.dart';
import '../recommendations/household_inbox_panel.dart';
import '../recommendations/import_recommendation_panel.dart';
import '../recommendations/recommended_by_field.dart';
import '../recommendations/share_import_service.dart';
import '../shows/find_on_tmdb_dialog.dart';
import '../shows/just_watch_credit.dart';
import '../shows/media_type_widgets.dart';
import '../shows/movie_availability.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';
import '../shows/where_to_watch_dialog.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import '../theme/tap_twice_delete_button.dart';
import '../tmdb/tmdb_models.dart';
import 'movie_watch_list.dart';
import 'page_filter_sheet.dart';
import 'page_header.dart';

/// Recs, styled after the web `RecList` page: an in-page header and the
/// web's recommendation cards, with colors and sizes from its Tailwind
/// classes via [MyTvColors].
class RecsTabContent extends StatefulWidget {
  const RecsTabContent({
    super.key,
    required this.recommendations,
    required this.shows,
    required this.sources,
    required this.posterUrlForPath,
    required this.recommendedBy,
    required this.searchShows,
    required this.onSaveRecommendation,
    required this.onAcceptRecommendation,
    required this.onDeleteRecommendation,
    required this.onMissingDetails,
    required this.onFindOnTmdb,
    required this.onShare,
    required this.onOpenFriendNetwork,
    required this.checkShareCode,
    required this.importShareCode,
    required this.checkFriendInvite,
    required this.onAddSource,
    required this.householdInbox,
    this.householdInboxOffline = false,
    required this.onAcceptInboxItem,
    required this.onDeclineInboxItem,
    this.profileButton,
    this.filterButton,
    this.onClearFilter,
  });

  final List<LocalRecommendation> recommendations;
  final List<LocalShow> shows;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;

  /// Friends and recommender rows, for the cards and the add form.
  final RecommendedByContext recommendedBy;
  final Future<List<TmdbSearchResult>> Function(String query) searchShows;

  /// Returns whether it was saved; the add form closes only if it was.
  final Future<bool> Function(RecommendationDraft draft) onSaveRecommendation;

  /// Returns whether the recommendation was accepted. The card's Accept
  /// button stays disabled unless it was not, so a double tap cannot create
  /// two shows.
  final Future<bool> Function(LocalRecommendation) onAcceptRecommendation;
  final ValueChanged<LocalRecommendation> onDeleteRecommendation;

  /// The details line for a card whose recommendation has a TMDB id; null
  /// when they cannot be had, and the card shows no line.
  /// Asks for TMDB details for a recommendation that has none stored, so
  /// its card can show the details line. The page reloads once they are.
  final void Function(LocalRecommendation recommendation) onMissingDetails;

  /// Find on TMDB, for a recommendation with no TMDB id.
  final ValueChanged<LocalRecommendation> onFindOnTmdb;

  /// Opens the Share sheet with no shows picked yet.
  final VoidCallback onShare;

  /// Opens Friend Network, with the Add Friend form filled in when given a
  /// draft (from a pasted invite or an unknown sender).
  final void Function([FriendDraft? draft]) onOpenFriendNetwork;
  final Future<ShareImportCheck> Function(Map<String, Object?> code)
  checkShareCode;
  final Future<int> Function(ShareImportPreview preview) importShareCode;
  final Future<String?> Function(String friendProfileId) checkFriendInvite;

  /// Makes a service a source, from a card's Where to watch dialog.
  final Future<void> Function(String name) onAddSource;

  /// Household sends waiting for this profile, listed in the import panel.
  /// Empty without a server.
  final List<HouseholdInboxItem> householdInbox;

  /// The inbox is the copy from the last load because the server cannot be
  /// reached, so it cannot be acted on.
  final bool householdInboxOffline;
  final ValueChanged<HouseholdInboxItem> onAcceptInboxItem;
  final ValueChanged<HouseholdInboxItem> onDeclineInboxItem;
  final Widget? profileButton;

  /// The page filter's header button, at the left of the header buttons.
  final Widget? filterButton;

  /// Clears the page filter; given while it is on, when an empty list shows
  /// that nothing matches it in place of the page's empty copy.
  final VoidCallback? onClearFilter;

  @override
  State<RecsTabContent> createState() => _RecsTabContentState();
}

/// The panel open under the header. As on the web, at most one is.
enum _RecsPanel { none, add, import }

class _RecsTabContentState extends State<RecsTabContent> {
  _RecsPanel _panel = _RecsPanel.none;

  bool get _adding => _panel == _RecsPanel.add;

  Future<void> _save(RecommendationDraft draft) async {
    final saved = await widget.onSaveRecommendation(draft);
    if (saved && mounted) setState(() => _panel = _RecsPanel.none);
  }

  @override
  Widget build(BuildContext context) {
    final widget = this.widget;
    final libraryMatches = _LibraryMatcher(widget.shows);
    final palette = MyTvPalette.of(context);
    final today = MovieAvailabilityRules.todayCalendarDate();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        PageHeader(
          title: 'Recommendations',
          subtitle: 'What friends are watching',
          leading: widget.profileButton,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              ?widget.filterButton,
              PageIconButton(
                icon: Icons.people_outline,
                tooltip: 'Friend Network',
                onPressed: () => widget.onOpenFriendNetwork(),
                background: palette.surfaceMuted,
                foreground: palette.textMedium,
              ),
              PageIconButton(
                icon: Icons.upload,
                tooltip: 'Share Recommendations',
                onPressed: widget.onShare,
              ),
              _CountBadge(
                count: widget.householdInbox.length,
                child: PageIconButton(
                  icon: Icons.download,
                  tooltip: 'Import Recommendations',
                  onPressed: () => setState(() => _panel = _RecsPanel.import),
                ),
              ),
              // Open, the web's button turns solid and closes the form,
              // which also clears it.
              PageIconButton(
                icon: _adding ? Icons.close : Icons.add,
                tooltip: _adding ? 'Cancel' : 'Add Recommendation',
                onPressed: () => setState(
                  () => _panel = _adding ? _RecsPanel.none : _RecsPanel.add,
                ),
                background: _adding ? palette.accent : palette.accentTint,
                foreground: _adding ? palette.onAccent : palette.onAccentTint,
                shadow: true,
              ),
            ],
          ),
        ),
        if (_adding) ...[
          AddRecommendationForm(
            recommendedBy: widget.recommendedBy,
            searchShows: widget.searchShows,
            onSave: _save,
          ),
          const SizedBox(height: 32),
        ],
        if (_panel == _RecsPanel.import) ...[
          ImportRecommendationPanel(
            checkShareCode: widget.checkShareCode,
            importShareCode: widget.importShareCode,
            checkFriendInvite: widget.checkFriendInvite,
            onAddFriend: widget.onOpenFriendNetwork,
            onClose: () {
              if (mounted) setState(() => _panel = _RecsPanel.none);
            },
          ),
          const SizedBox(height: 32),
          if (widget.householdInbox.isNotEmpty) ...[
            HouseholdInboxPanel(
              items: widget.householdInbox,
              offline: widget.householdInboxOffline,
              posterUrlForPath: widget.posterUrlForPath,
              onAccept: widget.onAcceptInboxItem,
              onDecline: widget.onDeclineInboxItem,
            ),
            const SizedBox(height: 32),
          ],
        ],
        if (widget.recommendations.isEmpty && widget.onClearFilter != null)
          FilterEmptyState(onClear: widget.onClearFilter!)
        else if (widget.recommendations.isEmpty)
          const _EmptyState()
        else
          for (final (index, recommendation)
              in widget.recommendations.indexed) ...[
            if (index > 0) const SizedBox(height: 16),
            _RecCard(
              // Keeps a card's delete confirmation with its recommendation
              // when the list changes.
              key: ValueKey(recommendation.id),
              recommendation: recommendation,
              recommendedBy: recommendedByNames(
                widget.recommendedBy,
                'recommendation',
                recommendation.id,
              ),
              existingShow: libraryMatches.find(recommendation),
              sources: widget.sources,
              today: today,
              posterUrlForPath: widget.posterUrlForPath,
              onMissingDetails: widget.onMissingDetails,
              onFindOnTmdb: widget.onFindOnTmdb,
              onAddSource: widget.onAddSource,
              onAccept: () => widget.onAcceptRecommendation(recommendation),
              onDelete: () => widget.onDeleteRecommendation(recommendation),
            ),
          ],
        // The cards' watch lines are JustWatch data, credited as the web
        // credits it under the list.
        if (widget.recommendations.any((rec) => rec.tmdbData != null))
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: JustWatchCredit(textAlign: TextAlign.center),
          ),
      ],
    );
  }
}

/// A source's name as a card shows it, marked when it is paused.
String sourceLabel(String name, List<LocalSource> sources) {
  final source = SourceHelper.sourceByServiceName(sources, name);
  final label = SourceHelper.displaySourceName(name, sources);
  return source != null && !SourceHelper.effectiveActive(source, sources)
      ? '$label · paused'
      : label;
}

/// The web `watchLine`: where this profile can watch a recommendation, for
/// its card. A movie's availability line as the Movies view writes it, or
/// the sources a show is on, or where else it is when it is on none of them
/// ([SourceHelper.elsewhereAvailability]); never the recommendation's own
/// service, which is where the recommender watches it
/// ([SourceHelper.recommendationServices]). Null when nothing is known.
String? recommendationWatchLine(
  LocalRecommendation recommendation,
  List<LocalSource> sources,
  String today,
) {
  final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
  final mediaType = ShowPayloadHelper.mediaTypeOf(raw);
  final tmdbData = recommendation.tmdbData;
  if (mediaType == MediaType.movie) {
    if (tmdbData == null) return null;
    final availability = MovieAvailabilityRules.availability(
      tmdbData,
      sources,
      today,
    );
    return movieAvailabilityText(availability.line, today);
  }
  final names = SourceHelper.recommendationServices(
    mediaType: mediaType,
    service: recommendation.service,
    tmdbData: tmdbData,
    sources: sources,
  );
  if (names.isNotEmpty) {
    return 'On ${names.map((name) => sourceLabel(name, sources)).join(', ')}';
  }
  final elsewhere = SourceHelper.elsewhereAvailability(tmdbData);
  switch (elsewhere?.kind) {
    case ElsewhereKind.streaming:
      final all = elsewhere!.names;
      final shown = all.take(_elsewhereNamesShown).join(', ');
      final more = all.length - _elsewhereNamesShown;
      return 'Not on your sources · streaming on $shown'
          '${more > 0 ? ' +$more' : ''}';
    case ElsewhereKind.rentOrBuy:
      return 'Not on your sources · rent or buy';
    case ElsewhereKind.notStreaming:
      return 'Not streaming';
    case null:
      return null;
  }
}

/// Services named on a card before "+N"; the rest are in Where to watch.
const _elsewhereNamesShown = 2;

/// The web `recommendationDetailsLine`: the line under a recommendation's
/// title in its Where to watch dialog. Year, then seasons for a show or
/// running time for a movie, then TMDB's rating.
String? recommendationDetailsLine(
  MediaType mediaType,
  Map<String, Object?> tmdbData,
) {
  final summary = TmdbShowSummary.fromDetails(tmdbData);
  final runtime = ShowPayloadHelper.asIntValue(tmdbData['runtime']);
  final seasons = summary.seasonsCount;
  final parts = [
    ?summary.year,
    if (mediaType == MediaType.movie && runtime != null && runtime > 0)
      '${runtime ~/ 60}h ${runtime % 60}m',
    if (mediaType != MediaType.movie && seasons != null)
      '$seasons Season${seasons == 1 ? '' : 's'}',
    if (summary.rating != null) '${summary.rating}% on TMDB',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// The web's red count on the header's Import button: how many household
/// sends are waiting.
class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return child;
    final palette = MyTvPalette.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          top: -4,
          right: -4,
          child: IgnorePointer(
            child: Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.badge,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$count',
                semanticsLabel: '$count waiting',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: palette.onDanger,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Finds the library show a recommendation is already tracked as, with the
/// web `RecCard` rule (`isSameTitle`): the same media type, and the same
/// TMDB id or the same title ignoring case. Each show's raw JSON is decoded
/// once per build rather than once per card.
class _LibraryMatcher {
  _LibraryMatcher(List<LocalShow> shows)
    : _shows = [
        for (final show in shows)
          (show: show, key: ShowPayloadHelper.titleKeyOfShow(show)),
      ];

  final List<({LocalShow show, TitleKey key})> _shows;

  LocalShow? find(LocalRecommendation recommendation) {
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    final key = (
      title: recommendation.title,
      mediaType: ShowPayloadHelper.mediaTypeOf(raw),
      tmdbId: ShowPayloadHelper.asIntValue(raw['tmdbId']),
    );
    return _shows
        .where((entry) => isSameTitle(entry.key, key))
        .firstOrNull
        ?.show;
  }
}

class _RecCard extends StatelessWidget {
  const _RecCard({
    super.key,
    required this.recommendation,
    required this.recommendedBy,
    required this.existingShow,
    required this.sources,
    required this.today,
    required this.posterUrlForPath,
    required this.onMissingDetails,
    required this.onFindOnTmdb,
    required this.onAddSource,
    required this.onAccept,
    required this.onDelete,
  });

  final LocalRecommendation recommendation;

  /// Who recommended it, names joined by ", ".
  final String recommendedBy;
  final LocalShow? existingShow;
  final List<LocalSource> sources;

  /// The local calendar date, for a movie's availability line.
  final String today;
  final String? Function(String? path) posterUrlForPath;

  /// Asks for TMDB details for a recommendation that has none stored, so
  /// its card can show the details line. The page reloads once they are.
  final void Function(LocalRecommendation recommendation) onMissingDetails;

  /// Find on TMDB, for a recommendation with no TMDB id.
  final ValueChanged<LocalRecommendation> onFindOnTmdb;

  /// Makes a service a source, from the Where to watch dialog.
  final Future<void> Function(String name) onAddSource;
  final Future<bool> Function() onAccept;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    final tmdbId = ShowPayloadHelper.asIntValue(raw['tmdbId']);
    final canAskForDetails = tmdbId != null;
    final tmdbData = recommendation.tmdbData;
    final summary = tmdbData == null
        ? null
        : TmdbShowSummary.fromDetails(tmdbData);
    final posterUrl = ShowPayloadHelper.posterUrl(
      raw,
      posterUrlForPath,
      tmdbSize: ShowPayloadHelper.cardPosterSize,
    );
    final duplicateBadge = existingShow == null
        ? null
        : existingShow!.isArchived
        ? 'Already Watched'
        : 'Already in Library';
    final watchLine = recommendationWatchLine(recommendation, sources, today);
    final notes = recommendation.notes?.trim() ?? '';
    final palette = MyTvPalette.of(context);

    final mediaType = ShowPayloadHelper.mediaTypeOf(raw);

    // A card with TMDB details opens them, with where the title can be
    // watched; one typed in by hand has nothing more to show.
    void openDetails() => showWhereToWatchDialog(
      context: context,
      heading: recommendation.title,
      subheading: recommendationDetailsLine(mediaType, tmdbData!),
      tmdbData: tmdbData,
      sources: sources,
      onAddSource: onAddSource,
      about: _RecommendationAbout(
        mediaType: mediaType,
        tmdbData: tmdbData,
        watchLine: watchLine,
        recommendedBy: recommendedBy,
        notes: notes,
      ),
      actions: (_) => _RecDetailsActions(
        canAccept: duplicateBadge == null,
        onAccept: onAccept,
        onDelete: onDelete,
      ),
    );

    // The web card is `bg-white rounded-2xl border border-zinc-100` with no
    // shadow, unlike the shared [SurfaceCard].
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tmdbData == null ? null : openDetails,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _RecPoster(url: posterUrl),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  recommendation.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                    color: palette.text,
                                  ),
                                ),
                                // TV or Movie, since a series and a film can
                                // share a name.
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Row(
                                    spacing: 6,
                                    children: [
                                      MediaTypeBadge(
                                        mediaType:
                                            ShowPayloadHelper.mediaTypeOf(raw),
                                      ),
                                      if (duplicateBadge != null)
                                        ExistingShowBadge(
                                          label: duplicateBadge,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (duplicateBadge == null)
                          _AcceptButton(onAccept: onAccept),
                        const SizedBox(width: 4),
                        TapTwiceDeleteButton(
                          tooltip: 'Delete recommendation',
                          onDelete: onDelete,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    _MetaLine(
                      watchLine: watchLine,
                      recommender: recommendedBy.isEmpty
                          ? 'Anonymous'
                          : recommendedBy,
                    ),
                    if (summary != null)
                      _DetailsLine(summary: summary)
                    else if (canAskForDetails)
                      _AskForDetails(
                        onAsk: () => onMissingDetails(recommendation),
                      )
                    else
                      FindOnTmdbLink(onTap: () => onFindOnTmdb(recommendation)),
                    if (notes.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '"$notes"',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.625,
                            fontStyle: FontStyle.italic,
                            color: palette.textSecondary,
                          ),
                        ),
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

/// The web `RecommendationAbout`: what a recommendation's Where to watch
/// dialog shows above the providers. The card's watch line, the overview,
/// a show's networks, and who recommended it with their notes in full.
class _RecommendationAbout extends StatelessWidget {
  const _RecommendationAbout({
    required this.mediaType,
    required this.tmdbData,
    required this.watchLine,
    required this.recommendedBy,
    required this.notes,
  });

  final MediaType mediaType;
  final Map<String, Object?> tmdbData;
  final String? watchLine;
  final String recommendedBy;
  final String notes;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final overview = ShowPayloadHelper.asStringValue(tmdbData['overview']);
    final networks = mediaType == MediaType.movie
        ? const <String>[]
        : [
            for (final network
                in (tmdbData['networks'] as List<dynamic>? ?? const []))
              if (network is Map &&
                  network['name'] is String &&
                  (network['name'] as String).isNotEmpty)
                network['name'] as String,
          ];
    final small = TextStyle(fontSize: 12, color: palette.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        if (watchLine != null)
          Text(
            watchLine!,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: palette.accent,
            ),
          ),
        if (overview != null && overview.isNotEmpty)
          Text(
            overview,
            style: TextStyle(fontSize: 14, height: 1.6, color: palette.text),
          ),
        if (networks.isNotEmpty)
          Text(
            '${networks.length == 1 ? 'Network' : 'Networks'}: '
            '${networks.join(', ')}',
            style: small,
          ),
        Row(
          spacing: 4,
          children: [
            Icon(Icons.person_outline, size: 12, color: palette.textSecondary),
            Expanded(
              child: Text(
                'Recommended by '
                '${recommendedBy.isEmpty ? 'Anonymous' : recommendedBy}',
                style: small,
              ),
            ),
          ],
        ),
        if (notes.isNotEmpty)
          Text(
            '"$notes"',
            style: small.copyWith(fontStyle: FontStyle.italic, height: 1.6),
          ),
      ],
    );
  }
}

/// The web's grey line under the recommender: year, seasons and TMDB
/// rating, from the recommendation's stored TMDB details.
class _DetailsLine extends StatelessWidget {
  const _DetailsLine({required this.summary});

  final TmdbShowSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final style = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w500,
      color: palette.textSecondary,
    );
    final seasons = summary.seasonsCount;
    final rating = summary.rating;
    final parts = <Widget>[
      if (summary.year != null) Text(summary.year!, style: style),
      if (seasons != null)
        Text('$seasons Season${seasons == 1 ? '' : 's'}', style: style),
      if (rating != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            const Icon(
              Icons.star_rounded,
              size: 10,
              color: MyTvColors.yellow400,
            ),
            Text('$rating%', style: style),
          ],
        ),
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        spacing: 8,
        children: [
          for (final (index, part) in parts.indexed) ...[
            if (index > 0)
              Text(
                '•',
                style: TextStyle(fontSize: 10, color: palette.textFaint),
              ),
            part,
          ],
        ],
      ),
    );
  }
}

/// Stands in for the details line of a card with no stored details, and
/// asks for them once when the card appears.
class _AskForDetails extends StatefulWidget {
  const _AskForDetails({required this.onAsk});

  final VoidCallback onAsk;

  @override
  State<_AskForDetails> createState() => _AskForDetailsState();
}

class _AskForDetailsState extends State<_AskForDetails> {
  @override
  void initState() {
    super.initState();
    // After the frame, so asking never changes state mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onAsk();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _RecPoster extends StatelessWidget {
  const _RecPoster({required this.url});

  final String? url;

  static const _width = 64.0;
  static const _height = 96.0;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final placeholder = Center(
      child: Icon(
        Icons.chat_bubble_outline,
        size: 24,
        color: palette.textFaint,
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: palette.surfaceMuted,
        child: SizedBox(
          width: _width,
          height: _height,
          child: url == null
              ? placeholder
              : PosterImage(
                  url: url!,
                  width: _width,
                  height: _height,
                  loading: const SizedBox.shrink(),
                  placeholder: placeholder,
                ),
        ),
      ),
    );
  }
}

/// The indigo line under the title: service, then who recommended it.
class _MetaLine extends StatelessWidget {
  const _MetaLine({required this.watchLine, required this.recommender});

  /// Where this profile can watch it ([recommendationWatchLine]).
  final String? watchLine;
  final String recommender;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final style = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w900,
      letterSpacing: -0.5,
      color: palette.accent,
    );
    return Row(
      children: [
        if (watchLine != null) ...[
          Flexible(
            child: Text(
              watchLine!.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              '•',
              style: TextStyle(fontSize: 10, color: palette.textFaint),
            ),
          ),
        ],
        Icon(Icons.person_outline, size: 10, color: palette.accent),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            recommender.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ],
    );
  }
}

/// The web's indigo check button. Like the web it stays disabled after a
/// successful accept, until the card leaves the list.
class _AcceptButton extends StatefulWidget {
  const _AcceptButton({required this.onAccept});

  final Future<bool> Function() onAccept;

  @override
  State<_AcceptButton> createState() => _AcceptButtonState();
}

class _AcceptButtonState extends State<_AcceptButton> {
  bool _accepting = false;

  Future<void> _onTap() async {
    setState(() => _accepting = true);
    final accepted = await widget.onAccept();
    if (!accepted && mounted) setState(() => _accepting = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Tooltip(
      message: 'Accept & Watch Now',
      child: Material(
        color: palette.accentTint,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: _accepting ? null : _onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(Icons.check, size: 14, color: palette.accentMuted),
          ),
        ),
      ),
    );
  }
}

/// Accept and Delete in a recommendation's details, as the web's
/// `RecCard` passes to `WhereToWatchModal`. Accepting leaves the details
/// open until the show is accepted, so a dismissed "Where will you watch
/// it?" returns to them; Delete asks again before it deletes. Either one
/// done closes the details.
class _RecDetailsActions extends StatefulWidget {
  const _RecDetailsActions({
    required this.canAccept,
    required this.onAccept,
    required this.onDelete,
  });

  /// False when the title is already in the library, as on the card.
  final bool canAccept;
  final Future<bool> Function() onAccept;
  final VoidCallback onDelete;

  @override
  State<_RecDetailsActions> createState() => _RecDetailsActionsState();
}

class _RecDetailsActionsState extends State<_RecDetailsActions> {
  bool _accepting = false;
  bool _confirmingDelete = false;

  Future<void> _accept() async {
    setState(() => _accepting = true);
    final accepted = await widget.onAccept();
    if (!mounted) return;
    if (accepted) {
      Navigator.of(context).pop();
    } else {
      setState(() => _accepting = false);
    }
  }

  void _delete() {
    if (!_confirmingDelete) {
      setState(() => _confirmingDelete = true);
      return;
    }
    Navigator.of(context).pop();
    widget.onDelete();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    const padding = EdgeInsets.symmetric(vertical: 12);
    const label = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);
    return Row(
      spacing: 8,
      children: [
        if (widget.canAccept)
          Expanded(
            child: FilledButton.icon(
              onPressed: _accepting ? null : _accept,
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.onAccent,
                shape: shape,
                padding: padding,
                textStyle: label,
              ),
              icon: const Icon(Icons.check, size: 16),
              label: Text(_accepting ? 'Accepting…' : 'Accept'),
            ),
          ),
        Expanded(
          child: FilledButton.icon(
            onPressed: _delete,
            style: FilledButton.styleFrom(
              backgroundColor: _confirmingDelete
                  ? palette.danger
                  : palette.surfaceMuted,
              foregroundColor: _confirmingDelete
                  ? palette.onDanger
                  : palette.textMedium,
              shape: shape,
              padding: padding,
              textStyle: label,
            ),
            icon: const Icon(Icons.delete_outline, size: 16),
            label: Text(_confirmingDelete ? 'Confirm delete' : 'Delete'),
          ),
        ),
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
      child: Column(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.accentTint,
              shape: BoxShape.circle,
            ),
            child: SizedBox(
              width: 80,
              height: 80,
              child: Icon(
                Icons.people_outline,
                size: 40,
                color: palette.accentFaint,
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'NO RECOMMENDATIONS',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.4,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: 200,
            child: Text(
              'Connect with friends and swap codes to fill this space!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.625,
                fontStyle: FontStyle.italic,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
