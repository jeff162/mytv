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
import '../recommendations/share_bundle.dart';
import '../recommendations/share_import_service.dart';
import '../shows/poster_image.dart';
import '../shows/show_payload_helper.dart';
import '../shows/title_identity.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import '../theme/tap_twice_delete_button.dart';
import '../tmdb/tmdb_models.dart';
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
    required this.onShare,
    required this.onOpenFriendNetwork,
    required this.checkShareCode,
    required this.importShareCode,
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

  /// Opens the Share sheet with no shows picked yet.
  final VoidCallback onShare;

  /// Opens Friend Network, with the Add Friend form filled in when given a
  /// draft (from a pasted invite or an unknown sender).
  final void Function([FriendDraft? draft]) onOpenFriendNetwork;
  final Future<ShareImportCheck> Function(ShareEnvelope envelope)
  checkShareCode;
  final Future<int> Function(ShareImportPreview preview) importShareCode;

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
              posterUrlForPath: widget.posterUrlForPath,
              onMissingDetails: widget.onMissingDetails,
              onAccept: () => widget.onAcceptRecommendation(recommendation),
              onDelete: () => widget.onDeleteRecommendation(recommendation),
            ),
          ],
      ],
    );
  }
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
    required this.posterUrlForPath,
    required this.onMissingDetails,
    required this.onAccept,
    required this.onDelete,
  });

  final LocalRecommendation recommendation;

  /// Who recommended it, names joined by ", ".
  final String recommendedBy;
  final LocalShow? existingShow;
  final List<LocalSource> sources;
  final String? Function(String? path) posterUrlForPath;

  /// Asks for TMDB details for a recommendation that has none stored, so
  /// its card can show the details line. The page reloads once they are.
  final void Function(LocalRecommendation recommendation) onMissingDetails;
  final Future<bool> Function() onAccept;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final raw = ShowPayloadHelper.decodeObjectMap(recommendation.rawJson);
    final tmdbId = ShowPayloadHelper.asIntValue(raw['tmdbId']);
    // Details come from TMDB's TV endpoints, so a movie has none to ask for.
    final canAskForDetails =
        tmdbId != null && ShowPayloadHelper.mediaTypeOf(raw) == MediaType.tv;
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
        : 'Already Watching';
    final serviceName = SourceHelper.displaySourceName(
      recommendation.service,
      sources,
    );
    final notes = recommendation.notes?.trim() ?? '';
    final palette = MyTvPalette.of(context);

    // The web card is `bg-white rounded-2xl border border-zinc-100` with no
    // shadow, unlike the shared [SurfaceCard].
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.border),
      ),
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
                              if (duplicateBadge != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: ExistingShowBadge(
                                    label: duplicateBadge,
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
                    serviceName: serviceName,
                    recommender: recommendedBy.isEmpty
                        ? 'Anonymous'
                        : recommendedBy,
                  ),
                  if (summary != null)
                    _DetailsLine(summary: summary)
                  else if (canAskForDetails)
                    _AskForDetails(
                      onAsk: () => onMissingDetails(recommendation),
                    ),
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
  const _MetaLine({required this.serviceName, required this.recommender});

  final String serviceName;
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
        if (serviceName.isNotEmpty) ...[
          Flexible(
            child: Text(
              serviceName.toUpperCase(),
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
