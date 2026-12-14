// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../home/page_header.dart';
import '../scheduler/task_error_policy.dart';
import '../local/local_models.dart';
import '../recommendations/recommended_by_field.dart';
import '../recommendations/recommender_rows.dart';
import '../sources/source_helper.dart';
import '../theme/dashed_border.dart';
import '../theme/mytv_theme.dart';
import '../tmdb/tmdb_models.dart';
import '../tmdb/tmdb_service.dart';
import 'media_type_widgets.dart';
import 'season_options.dart';
import 'service_picker.dart';
import 'show_payload_helper.dart';
import 'show_status.dart';
import 'title_identity.dart';

class CreateShowRequest {
  const CreateShowRequest({
    required this.title,
    required this.service,
    required this.status,
    required this.mediaType,
    this.tmdbBundle,
    this.payloadUpdates = const <String, Object?>{},
    this.recommenders = const [],
  });

  final String title;
  final String? service;
  final String status;
  final MediaType mediaType;
  final TmdbShowBundle? tmdbBundle;

  /// Who recommended it, from the "Recommended by" field.
  final List<RecommenderEntry> recommenders;

  /// The starting position: `currentSeason`, `currentEpisode` and, for a
  /// show found on TMDB, `lastAcknowledgedEpisode`; and the notes,
  /// `comments`, when there are any.
  final Map<String, Object?> payloadUpdates;
}

/// Badge for a search result already in the library, by its status. The web
/// `AddShowModal` uses the same labels.
String trackedShowLabel(String status) {
  return switch (status) {
    ShowStatus.wantToWatch => 'Want to Watch',
    'archived' => 'Archived',
    'completed' => 'Completed',
    _ => 'Tracking',
  };
}

/// Add Show, ported from the web `AddShowModal`. Three steps:
///
/// - **Search** (only when [searchShows] is given, the "search for matches"
///   setting): TV and movie suggestions, each with a TV or Movie badge,
///   appear from three characters, 400 ms after typing stops. Results
///   already in the library (matched by media type and TMDB id through
///   [trackedStatusByTitle]) show a status badge, are dimmed and cannot be
///   picked; three show at first, preferring untracked ones, with "See all".
///   Enter or the arrow takes the first untracked result. No match, or a
///   failed fetch, goes to manual entry with the title filled in.
/// - **Confirm**: the picked title with its badge. A show also has its
///   service, season, last episode and "I'm Caught Up". The service is
///   picked for the user only when exactly one of their sources carries the
///   show (`SourceHelper.suggestServices`). Each season's episodes load from
///   TMDB when the stored data has only a count, as the web fetches them. A
///   movie has none of these: its availability comes from all its providers
///   (architecture.md → Titles: TV and movies).
/// - **Manual**: title and TV / Movie, and for TV the service and season
///   and episode numbers. A title of the same type already among
///   [libraryTitles] (ignoring case and surrounding spaces) is pointed out
///   but can still be added, since titles can repeat.
///
/// On save, "I'm Caught Up" moves the position to the latest aired episode
/// unless that is a special ([ShowStatus.addedPosition]), and a show found on TMDB acknowledges that episode, so it does not show as
/// new straight away. A movie keeps the default position, which nothing
/// reads. Difference from the web: a new show starts at its first regular
/// season rather than at Specials, which the season list puts first.
Future<CreateShowRequest?> showCreateShowDialog({
  required BuildContext context,
  required Future<List<TmdbSearchResult>> Function(String query)? searchShows,
  required TmdbBundleFetcher fetchBundle,
  required Future<List<Map<String, Object?>>> Function(int tmdbId, int season)
  fetchSeasonEpisodes,
  required List<LocalSource> sources,
  Map<String, String> trackedStatusByTitle = const <String, String>{},
  List<LibraryTitle> libraryTitles = const <LibraryTitle>[],
  RecommendedByContext? recommendedBy,
}) {
  return showDialog<CreateShowRequest>(
    context: context,
    builder: (context) => _AddShowDialog(
      searchShows: searchShows,
      fetchBundle: fetchBundle,
      fetchSeasonEpisodes: fetchSeasonEpisodes,
      sources: sources,
      trackedStatusByTitle: trackedStatusByTitle,
      libraryTitles: libraryTitles,
      recommendedBy: recommendedBy,
    ),
  );
}

/// A library title, for manual entry's same-title note.
typedef LibraryTitle = ({String title, MediaType mediaType});

enum _Step { search, confirm, manual }

class _AddShowDialog extends StatefulWidget {
  const _AddShowDialog({
    required this.searchShows,
    required this.fetchBundle,
    required this.fetchSeasonEpisodes,
    required this.sources,
    required this.trackedStatusByTitle,
    required this.libraryTitles,
    required this.recommendedBy,
  });

  final Future<List<TmdbSearchResult>> Function(String query)? searchShows;
  final TmdbBundleFetcher fetchBundle;
  final Future<List<Map<String, Object?>>> Function(int tmdbId, int season)
  fetchSeasonEpisodes;
  final List<LocalSource> sources;

  /// Library titles' statuses by [tmdbTitleKey].
  final Map<String, String> trackedStatusByTitle;
  final List<LibraryTitle> libraryTitles;

  /// Who recommended it and why, so a show added on a friend's word records
  /// both from the start. Without it the dialog has neither field.
  final RecommendedByContext? recommendedBy;

  @override
  State<_AddShowDialog> createState() => _AddShowDialogState();
}

class _AddShowDialogState extends State<_AddShowDialog> {
  final _searchController = TextEditingController();
  final _manualTitleController = TextEditingController();
  final _seasonController = TextEditingController(text: '1');
  final _episodeController = TextEditingController();
  final _notesController = TextEditingController();
  final _recommendedByKey = GlobalKey<RecommendedByFieldState>();
  var _recommenders = <RecommenderEntry>[];

  late _Step _step = widget.searchShows == null ? _Step.manual : _Step.search;

  Timer? _searchTimer;
  var _searchId = 0;
  var _results = const <TmdbSearchResult>[];

  /// The text [_results] were searched for, or null when they answer
  /// none (cleared, or a failed search). Enter on the same text opens from
  /// them instead of searching TMDB again.
  String? _resultsQuery;
  var _showAllResults = false;
  var _loading = false;
  String? _error;

  /// Why Manual Entry opened on its own, after TMDB could not be reached.
  String? _manualNote;

  TmdbShowBundle? _bundle;

  /// The picked title's type, set with [_bundle].
  var _bundleMediaType = MediaType.tv;

  /// Manual entry's TV / Movie choice.
  var _manualMediaType = MediaType.tv;

  /// The picked show's TMDB data, with each season's episodes added as
  /// they load. Saved with the show.
  Map<String, Object?>? _tmdbData;
  var _suggestions = ServiceSuggestions.none;
  var _loadingEpisodes = false;
  var _episodesId = 0;

  var _service = '';
  var _season = 1;
  var _episode = 0;
  var _caughtUp = false;

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    _manualTitleController.dispose();
    _seasonController.dispose();
    _episodeController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  bool _isTracked(TmdbSearchResult result) =>
      _trackedStatus(widget.trackedStatusByTitle, result) != null;

  MediaType get _mediaType =>
      _step == _Step.confirm ? _bundleMediaType : _manualMediaType;

  bool get _isMovie => _mediaType == MediaType.movie;

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    final query = value.trim();
    if (query.length < 3) {
      _searchId++;
      setState(() {
        _results = const [];
        _resultsQuery = null;
        _showAllResults = false;
      });
      return;
    }
    _searchTimer = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(_loadSuggestions(query)),
    );
  }

  Future<void> _loadSuggestions(String query) async {
    final searchShows = widget.searchShows;
    if (searchShows == null) return;
    final searchId = ++_searchId;
    try {
      final results = await searchShows(query);
      if (!mounted || searchId != _searchId) return;
      setState(() {
        _results = results;
        _resultsQuery = query;
        _showAllResults = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || searchId != _searchId) return;
      setState(() {
        _results = const [];
        _resultsQuery = null;
        _error = _searchFailureMessage(e);
      });
    }
  }

  /// Enter or the arrow: the first result not already in the library.
  /// Results already loaded for the same text are used as they are;
  /// searching again would only repeat the request.
  Future<void> _searchAndOpen() async {
    final searchShows = widget.searchShows;
    final query = _searchController.text.trim();
    if (searchShows == null || query.isEmpty || _loading) return;
    _searchTimer?.cancel();
    final searchId = ++_searchId;
    List<TmdbSearchResult> results;
    if (_resultsQuery == query) {
      results = _results;
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
      try {
        results = await searchShows(query);
      } catch (e) {
        if (mounted && searchId == _searchId) {
          _goManual(query, _searchFailureMessage(e));
        }
        return;
      }
      if (!mounted || searchId != _searchId) return;
    }
    final match = results.where((result) => !_isTracked(result)).firstOrNull;
    if (match != null) {
      await _open(match, fallbackTitle: query);
    } else if (results.isNotEmpty) {
      // Everything found is already in the library: show why.
      setState(() {
        _loading = false;
        _results = results;
        _resultsQuery = query;
      });
    } else {
      _goManual(query);
    }
  }

  Future<void> _open(
    TmdbSearchResult result, {
    required String fallbackTitle,
  }) async {
    _searchTimer?.cancel();
    _searchId++;
    setState(() {
      _loading = true;
      _results = const [];
      _resultsQuery = null;
    });
    TmdbShowBundle bundle;
    try {
      bundle = await widget.fetchBundle(result.mediaType, result.tmdbId);
    } catch (e) {
      if (mounted) _goManual(fallbackTitle, _searchFailureMessage(e));
      return;
    }
    if (!mounted) return;

    final tmdbData = Map<String, Object?>.from(bundle.rawDetails);
    final suggestions = result.mediaType == MediaType.movie
        ? ServiceSuggestions.none
        : SourceHelper.suggestServices(tmdbData, widget.sources);
    setState(() {
      _loading = false;
      _bundle = bundle;
      _bundleMediaType = result.mediaType;
      _tmdbData = tmdbData;
      _suggestions = suggestions;
      _service = suggestions.single ?? '';
      _season = firstRegularSeason(_startingSeasons(tmdbData)) ?? 1;
      _episode = 0;
      _caughtUp = false;
      _step = _Step.confirm;
    });
    unawaited(_loadEpisodes());
  }

  /// What to say when a TMDB request fails, instead of the raw error: the
  /// show can always be entered by hand. A missing or refused key is said
  /// plainly, since the user can put that right in Local Configuration.
  static String _searchFailureMessage(Object error) {
    if (error is TmdbServiceException) {
      if (error.keyMissing) {
        return 'No TMDB API key on this device. Add one in Local '
            'Configuration to search, or enter the title manually.';
      }
      // TMDB answers 401 for a key it does not accept.
      if (error.statusCode == 401) {
        return "TMDB didn't accept this device's API key. Check it in Local "
            'Configuration, or enter the title manually.';
      }
    }
    return TaskErrorPolicy.isLikelyOfflineError(error)
        ? "Can't reach TMDB. You can still enter the title manually."
        : 'TMDB search failed. You can still enter the title manually.';
  }

  void _goManual([String? title, String? note]) {
    _searchTimer?.cancel();
    _searchId++;
    setState(() {
      _manualNote = note;
      _loading = false;
      _results = const [];
      _resultsQuery = null;
      _bundle = null;
      _tmdbData = null;
      _suggestions = ServiceSuggestions.none;
      if (title != null) _manualTitleController.text = title;
      _step = _Step.manual;
    });
  }

  /// Loads the chosen season's episodes when the stored data has only a
  /// count, as the web fetches them for every season it shows.
  Future<void> _loadEpisodes() async {
    final bundle = _bundle;
    final tmdbData = _tmdbData;
    final season = _season;
    if (bundle == null ||
        _bundleMediaType == MediaType.movie ||
        tmdbData == null ||
        hasStoredEpisodes(tmdbData, season)) {
      return;
    }
    final loadId = ++_episodesId;
    setState(() => _loadingEpisodes = true);
    try {
      final episodes = await widget.fetchSeasonEpisodes(bundle.tmdbId, season);
      if (!mounted || loadId != _episodesId) return;
      setState(() {
        if (episodes.isNotEmpty) {
          _tmdbData = withSeasonEpisodes(_tmdbData!, season, episodes);
        }
        _loadingEpisodes = false;
      });
    } catch (_) {
      // The episode count still offers a picker without names or dates.
      if (mounted && loadId == _episodesId) {
        setState(() => _loadingEpisodes = false);
      }
    }
  }

  void _back() {
    if (widget.searchShows != null) {
      setState(() {
        _step = _Step.search;
        _bundle = null;
        _tmdbData = null;
      });
      return;
    }
    // Manual entry only: Back clears the form.
    setState(() {
      _manualTitleController.clear();
      _seasonController.text = '1';
      _episodeController.clear();
      _service = '';
      _caughtUp = false;
      _manualMediaType = MediaType.tv;
    });
  }

  /// Specials are not offered: Last Episode would say nothing about whether
  /// the specials before it were watched, so they are marked in Update
  /// Progress instead.
  List<SeasonOption> _startingSeasons(Map<String, Object?>? tmdbData) =>
      withoutSpecials(seasonOptions(tmdbData));

  bool get _canSave =>
      !_loading &&
      (_step == _Step.confirm ||
          (_step == _Step.manual &&
              _manualTitleController.text.trim().isNotEmpty));

  /// Where a show not started is: its first regular season, or 1.
  int get _firstSeason => _step == _Step.confirm
      ? firstRegularSeason(_startingSeasons(_tmdbData)) ?? 1
      : 1;

  /// A position or being caught up starts the show without being told to.
  bool get _started =>
      _caughtUp ||
      (_step == _Step.manual
          ? (int.tryParse(_episodeController.text.trim()) ?? 0) > 0 ||
                (int.tryParse(_seasonController.text.trim()) ?? 1) >
                    _firstSeason
          : _episode > 0 || _season > _firstSeason);

  void _save({bool start = false}) {
    if (!_canSave) return;
    final bundle = _step == _Step.confirm ? _bundle : null;
    final tmdbData = _step == _Step.confirm ? _tmdbData : null;
    final title = bundle == null
        ? _manualTitleController.text.trim()
        : _tmdbTitle(tmdbData) ?? _searchController.text.trim();
    final isMovie = _isMovie;

    var season = _season;
    var episode = _episode;
    if (_step == _Step.manual) {
      season = int.tryParse(_seasonController.text.trim()) ?? 1;
      episode = int.tryParse(_episodeController.text.trim()) ?? 0;
    }
    final latest = isMovie
        ? null
        : ShowPayloadHelper.latestAiredEpisode(tmdbData);
    final caughtUp = _caughtUp && !isMovie;
    (season: season, episode: episode) = ShowStatus.addedPosition(
      isMovie: isMovie,
      caughtUp: caughtUp,
      latest: latest,
      season: season,
      episode: episode,
      firstSeason: _firstSeason,
    );

    final service = isMovie ? '' : _service.trim();
    final notes = _notesController.text.trim();
    final recommenders =
        _recommendedByKey.currentState?.commitTyped() ?? _recommenders;
    Navigator.of(context).pop(
      CreateShowRequest(
        title: title,
        service: service.isEmpty ? null : service,
        status: ShowStatus.added(
          isMovie: isMovie,
          start: start,
          caughtUp: caughtUp,
          hasAired: latest != null,
          season: season,
          episode: episode,
          firstSeason: _firstSeason,
        ),
        mediaType: _mediaType,
        tmdbBundle: bundle == null
            ? null
            : TmdbShowBundle(
                tmdbId: bundle.tmdbId,
                rawDetails: tmdbData!,
                posterUrl: bundle.posterUrl,
              ),
        payloadUpdates: {
          'currentSeason': season < 1 ? 1 : season,
          'currentEpisode': episode < 0 ? 0 : episode,
          if (bundle != null && latest != null)
            'lastAcknowledgedEpisode': 'S${latest.season}E${latest.episode}',
          if (notes.isNotEmpty) 'comments': _notesController.text,
        },
        recommenders: recommenders,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Tailwind `sm` breakpoint: below it the web's modal sits at the bottom.
    final isPhone = size.width < 640;
    final manual = _step == _Step.manual;
    final palette = MyTvPalette.of(context);

    return Dialog(
      alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: palette.borderStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 512,
          maxHeight: size.height * .85,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: manual ? 'Manual Entry' : 'Add Title',
                subtitle: manual ? 'Enter manually' : 'Search shows and movies',
                trailing: IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close,
                    size: 20,
                    color: palette.textTertiary,
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: _step == _Step.search
                      ? _buildSearch()
                      : _buildDetails(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearch() {
    final untracked = _results.where((r) => !_isTracked(r)).toList();
    final visible = _showAllResults
        ? _results
        : (untracked.isEmpty || _results.length == 1
              ? _results.take(3).toList()
              : untracked.take(3).toList());
    final hasHidden = !_showAllResults && _results.length > visible.length;
    final hasQuery = _searchController.text.trim().isNotEmpty;
    final palette = MyTvPalette.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchController,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (value) {
            setState(() {});
            _onSearchChanged(value);
          },
          onSubmitted: (_) => unawaited(_searchAndOpen()),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: palette.text,
          ),
          decoration: myTvInputDecoration(
            context,
            hint: 'Title...',
            inset: true,
            radius: 16,
            contentPadding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _ArrowButton(
                busy: _loading,
                onPressed: _loading || !hasQuery
                    ? null
                    : () => unawaited(_searchAndOpen()),
              ),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: TextStyle(fontSize: 12, color: palette.danger)),
        ],
        if (visible.isNotEmpty) ...[
          const SizedBox(height: 8),
          _ResultsList(
            results: visible,
            trackedStatusByTitle: widget.trackedStatusByTitle,
            expanded: _showAllResults,
            totalCount: hasHidden ? _results.length : null,
            onPick: (result) =>
                unawaited(_open(result, fallbackTitle: result.title)),
            onShowAll: () => setState(() => _showAllResults = true),
          ),
        ],
        const SizedBox(height: 16),
        _SkipSearchButton(onTap: _loading ? null : _goManual),
      ],
    );
  }

  /// The library title of the chosen type matching the hand-entered one, if
  /// any: a series and a film of one name are two titles. The web's
  /// `sameTitleShow` in `AddShowModal.tsx`.
  String? _sameTitleShow() {
    final key = _manualTitleController.text.trim().toLowerCase();
    if (key.isEmpty) return null;
    return widget.libraryTitles
        .where(
          (entry) =>
              entry.mediaType == _manualMediaType &&
              entry.title.trim().toLowerCase() == key,
        )
        .firstOrNull
        ?.title;
  }

  Widget _buildDetails() {
    final confirm = _step == _Step.confirm;
    final tmdbData = _tmdbData;
    final seasons = confirm
        ? _startingSeasons(tmdbData)
        : const <SeasonOption>[];
    final episodes = confirm
        ? episodeOptionsForSeason(tmdbData, _season)
        : const <EpisodeOption>[];
    final hasSeasonPicker = seasons.isNotEmpty;
    final isMovie = _isMovie;
    final hasEpisodePicker = confirm && episodes.isNotEmpty;
    // A dropdown's explicit style replaces the theme's font rather than
    // merging with it, so start from the theme.
    final fieldText = Theme.of(context).textTheme.titleSmall!
        .merge(_fieldText)
        .copyWith(color: MyTvPalette.of(context).text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (confirm)
          _ShowSummary(
            title: _tmdbTitle(tmdbData) ?? _searchController.text.trim(),
            mediaType: _bundleMediaType,
            year: tmdbData == null
                ? null
                : TmdbShowSummary.fromDetails(tmdbData).year,
            overview: ShowPayloadHelper.asStringValue(tmdbData?['overview']),
            posterUrl: _bundle?.posterUrl,
          )
        else ...[
          if (_manualNote case final note?) ...[
            Text(
              note,
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                color: MyTvPalette.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: 12),
          ],
          const _FieldLabel('Title'),
          TextField(
            controller: _manualTitleController,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            style: fieldText,
            decoration: _fieldDecoration(context, hint: 'Title...', radius: 16),
          ),
          if (_sameTitleShow() case final existing?)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
              child: Text(
                'You already have a ${isMovie ? 'movie' : 'show'} called '
                '“$existing”.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: MyTvPalette.of(context).caution.foreground,
                ),
              ),
            ),
          const SizedBox(height: 12),
          MediaTypeChoice(
            value: _manualMediaType,
            onChanged: (value) => setState(() => _manualMediaType = value),
          ),
        ],
        if (!isMovie) ...[
          const SizedBox(height: 16),
          ServicePicker(
            value: _service,
            sources: widget.sources,
            suggestions: _suggestions,
            onChanged: (value) => setState(() => _service = value),
          ),
          const SizedBox(height: 16),
          Opacity(
            opacity: _caughtUp ? 0.3 : 1,
            child: IgnorePointer(
              ignoring: _caughtUp,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _FieldLabel('Season'),
                        if (hasSeasonPicker)
                          DropdownButtonFormField<int>(
                            isExpanded: true,
                            initialValue: containsSeason(seasons, _season)
                                ? _season
                                : null,
                            decoration: _fieldDecoration(context),
                            style: fieldText,
                            items: [
                              for (final season in seasons)
                                DropdownMenuItem(
                                  value: season.number,
                                  child: Text(
                                    season.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              setState(() {
                                _season = value;
                                _episode = 0;
                              });
                              unawaited(_loadEpisodes());
                            },
                          )
                        else
                          TextField(
                            controller: _seasonController,
                            // The add button names where the title goes.
                            onChanged: (_) => setState(() {}),
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: fieldText,
                            decoration: _fieldDecoration(
                              context,
                              hint: 'Season #',
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _FieldLabel('Last Episode'),
                        if (confirm && (hasEpisodePicker || _loadingEpisodes))
                          DropdownButtonFormField<int>(
                            // Rebuilt per season so the new list's value shows.
                            key: ValueKey(
                              'episodes-$_season-${episodes.length}',
                            ),
                            isExpanded: true,
                            initialValue: containsEpisode(episodes, _episode)
                                ? _episode
                                : 0,
                            decoration: _fieldDecoration(context),
                            style: fieldText,
                            items: [
                              DropdownMenuItem(
                                value: 0,
                                child: Text(
                                  _loadingEpisodes ? '...' : 'Not started',
                                ),
                              ),
                              for (final episode in episodes)
                                DropdownMenuItem(
                                  value: episode.number,
                                  enabled: episode.isAired,
                                  child: Text(
                                    episode.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: _loadingEpisodes
                                ? null
                                : (value) {
                                    if (value == null) return;
                                    setState(() => _episode = value);
                                  },
                          )
                        else if (confirm)
                          // TMDB has no episodes for this season yet.
                          DropdownButtonFormField<int>(
                            isExpanded: true,
                            initialValue: 0,
                            decoration: _fieldDecoration(context),
                            style: fieldText,
                            items: const [
                              DropdownMenuItem(
                                value: 0,
                                child: Text('Not started'),
                              ),
                            ],
                            onChanged: (_) {},
                          )
                        else
                          TextField(
                            controller: _episodeController,
                            // The add button names where the title goes.
                            onChanged: (_) => setState(() {}),
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: fieldText,
                            decoration: _fieldDecoration(
                              context,
                              hint: 'Not started',
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _CaughtUpSwitch(
            value: _caughtUp,
            onChanged: (value) => setState(() => _caughtUp = value),
          ),
        ],
        if (widget.recommendedBy case final data?) ...[
          const SizedBox(height: 12),
          const _FieldLabel('Recommended by'),
          RecommendedByField(
            key: _recommendedByKey,
            entries: _recommenders,
            onChanged: (next) => setState(() => _recommenders = next),
            data: data,
          ),
          const SizedBox(height: 12),
          const _FieldLabel('Notes'),
          TextField(
            controller: _notesController,
            minLines: 2,
            maxLines: 4,
            style: const TextStyle(fontSize: 14),
            decoration: _fieldDecoration(
              context,
              hint: "Why it's worth watching...",
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            TextButton(
              onPressed: _back,
              style: TextButton.styleFrom(
                foregroundColor: MyTvPalette.of(context).textTertiary,
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              child: const Text(
                'BACK',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _AddButton(
                label: _isMovie || !_started
                    ? 'WANT TO WATCH'
                    : 'ADD TO WATCHING',
                onPressed: _canSave ? () => _save() : null,
              ),
            ),
          ],
        ),
        if (!_isMovie && !_started)
          TextButton(
            onPressed: _canSave ? () => _save(start: true) : null,
            child: const Text(
              'START WATCHING',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
            ),
          ),
      ],
    );
  }
}

const _fieldText = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);

String? _trackedStatus(
  Map<String, String> trackedStatusByTitle,
  TmdbSearchResult result,
) => trackedStatusByTitle[tmdbTitleKey(result.mediaType, result.tmdbId)];

/// TV details name the title `name`, movie details `title`.
String? _tmdbTitle(Map<String, Object?>? tmdbData) =>
    ShowPayloadHelper.asStringValue(tmdbData?['name'] ?? tmdbData?['title']);

InputDecoration _fieldDecoration(
  BuildContext context, {
  String? hint,
  double radius = 12,
}) {
  return myTvInputDecoration(
    context,
    hint: hint,
    inset: true,
    radius: radius,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.4,
          color: MyTvPalette.of(context).textTertiary,
        ),
      ),
    );
  }
}

class _ArrowButton extends StatelessWidget {
  const _ArrowButton({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Opacity(
      opacity: onPressed == null && !busy ? 0.3 : 1,
      child: Material(
        color: palette.accent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onPressed,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.onAccent,
                      ),
                    )
                  : Icon(
                      Icons.arrow_forward,
                      size: 20,
                      color: palette.onAccent,
                      semanticLabel: 'Search',
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultsList extends StatelessWidget {
  const _ResultsList({
    required this.results,
    required this.trackedStatusByTitle,
    required this.expanded,
    required this.totalCount,
    required this.onPick,
    required this.onShowAll,
  });

  final List<TmdbSearchResult> results;
  final Map<String, String> trackedStatusByTitle;
  final bool expanded;

  /// Set when some results are hidden, for the "See all" button.
  final int? totalCount;
  final ValueChanged<TmdbSearchResult> onPick;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: palette.shadowSm,
      ),
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: expanded ? 320 : 220),
              child: ListView.separated(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: results.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: palette.surfaceInset),
                itemBuilder: (context, index) {
                  final result = results[index];
                  final status = _trackedStatus(trackedStatusByTitle, result);
                  return _ResultRow(
                    result: result,
                    trackedStatus: status,
                    onTap: status == null ? () => onPick(result) : null,
                  );
                },
              ),
            ),
            if (totalCount != null)
              Material(
                color: palette.surfaceInset,
                child: InkWell(
                  onTap: onShowAll,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      'SEE ALL $totalCount RESULTS',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.6,
                        color: palette.accent,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.result,
    required this.trackedStatus,
    required this.onTap,
  });

  final TmdbSearchResult result;
  final String? trackedStatus;

  /// Null for a show already in the library.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final posterUrl = result.posterUrl;
    final status = trackedStatus;
    final palette = MyTvPalette.of(context);
    return Opacity(
      opacity: status == null ? 1 : 0.6,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: 40,
                  height: 56,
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
                        if (status != null) ...[
                          const SizedBox(width: 8),
                          _TrackedBadge(label: trackedShowLabel(status)),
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

class _TrackedBadge extends StatelessWidget {
  const _TrackedBadge({required this.label});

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

class _SkipSearchButton extends StatelessWidget {
  const _SkipSearchButton({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return CustomPaint(
      painter: DashedBorderPainter(color: palette.border),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'SKIP SEARCH AND ENTER MANUALLY',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.6,
                color: palette.textTertiary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShowSummary extends StatelessWidget {
  const _ShowSummary({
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

class _CaughtUpSwitch extends StatelessWidget {
  const _CaughtUpSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "I'M CAUGHT UP",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: palette.text,
                    ),
                  ),
                  Text(
                    'Watching, waiting for new episodes',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Colored by the theme's switch theme.
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({required this.label, required this.onPressed});

  final String label;

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Opacity(
      opacity: onPressed == null ? 0.3 : 1,
      child: Material(
        color: palette.accent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.6,
                color: palette.onAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
