// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'episode_marks.dart';
import 'season_options.dart';
import 'service_picker.dart';
import 'show_payload_helper.dart';
import 'show_status.dart';

class UpdateProgressRequest {
  const UpdateProgressRequest({
    required this.service,
    required this.status,
    required this.payloadUpdates,
    this.marks = const [],
  });

  final String? service;
  final String status;

  /// Only what changed: a new service alone is not a watch.
  final Map<String, Object?> payloadUpdates;

  /// The episodes whose mark changes ([changedMarks]).
  final List<MarkChange> marks;
}

/// Update Progress, ported from the web `UpdateProgressModal`, and opened
/// from both Watch Now and Library.
///
/// - What the user says about episodes is collected as choices
///   (`episode_marks.dart`) and shown as it would leave the show. Nothing is
///   written until Save, which the caller writes as one change with one
///   undo; closing discards it.
/// - Save sends only what changed, so changing the service, or looking at
///   another season, is not watching something. The status follows as the
///   web's: watching something, or I'm Caught Up, decides it
///   ([ShowStatus.afterProgress]).
/// - The season only says which episodes are listed. It opens at the show's
///   position, except that a caught-up show with a newly aired season opens
///   at that season. A show with no seasons known has no episode list, so its
///   position is typed.
/// - Seasons come from the show's stored TMDB data, which the daily refresh
///   keeps current, so the dialog works offline; the web asks TMDB each time.
///   A season stored with only a count loads its episodes from TMDB, as the
///   web does, and keeps the count-only list if that fails.
/// - Intentional difference: an episode that has not aired cannot be chosen
///   as watched up to here.
Future<UpdateProgressRequest?> showUpdateProgressDialog({
  required BuildContext context,
  required LocalShow show,
  required List<LocalSource> sources,
  required Future<List<Map<String, Object?>>> Function(int tmdbId, int season)
  fetchSeasonEpisodes,
}) {
  return showDialog<UpdateProgressRequest>(
    context: context,
    builder: (context) => _UpdateProgressDialog(
      show: show,
      sources: sources,
      fetchSeasonEpisodes: fetchSeasonEpisodes,
    ),
  );
}

class _UpdateProgressDialog extends StatefulWidget {
  const _UpdateProgressDialog({
    required this.show,
    required this.sources,
    required this.fetchSeasonEpisodes,
  });

  final LocalShow show;
  final List<LocalSource> sources;
  final Future<List<Map<String, Object?>>> Function(int tmdbId, int season)
  fetchSeasonEpisodes;

  @override
  State<_UpdateProgressDialog> createState() => _UpdateProgressDialogState();
}

class _UpdateProgressDialogState extends State<_UpdateProgressDialog> {
  late final Map<String, Object?> _payload = ShowPayloadHelper.decodeObjectMap(
    widget.show.rawJson,
  );
  late final ProgressState _current = ProgressState.of(_payload);
  late final int? _tmdbId = ShowPayloadHelper.extractTmdbIdFromShow(
    widget.show,
  );

  /// The stored TMDB data, with each season's episodes added as they load.
  /// Only the dialog uses the loaded episodes; the show keeps its stored
  /// data until the next refresh.
  late Map<String, Object?>? _tmdbData = ShowPayloadHelper.extractTmdbData(
    _payload,
  );
  late final ServiceSuggestions _suggestions = SourceHelper.suggestServices(
    _tmdbData,
    widget.sources,
  );

  final _seasonController = TextEditingController();
  final _episodeController = TextEditingController();

  /// The season listed.
  late int _season;
  var _choices = <EpisodeChoice>[];
  late String _service = (widget.show.service ?? '').trim();
  var _loadingEpisodes = false;
  var _episodesId = 0;

  ProgressState get _draft => applyChoices(_current, _choices);

  /// Said by the user, until they choose another position or undo something.
  bool get _caughtUp =>
      _choices.any((choice) => choice.kind == EpisodeChoiceKind.caughtUp) &&
      _choices.last.kind != EpisodeChoiceKind.notWatched;

  @override
  void initState() {
    super.initState();
    _season = _openingSeason();
    _seasonController.text = '${_current.currentSeason}';
    _episodeController.text = '${_current.currentEpisode}';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadEpisodes());
    });
  }

  @override
  void dispose() {
    _seasonController.dispose();
    _episodeController.dispose();
    super.dispose();
  }

  /// A caught-up show whose season has finished opens at the next season
  /// when it has episodes, as the web does.
  int _openingSeason() {
    final at = _current.currentSeason;
    if (widget.show.isArchived || !ShowPayloadHelper.hasNewContent(_payload)) {
      return at;
    }
    int episodeCount(int seasonNumber) {
      final seasons = _tmdbData?['seasons'];
      if (seasons is! List<dynamic>) return 0;
      for (final season in seasons.whereType<Map>()) {
        final number =
            ShowPayloadHelper.asIntValue(season['season_number']) ??
            ShowPayloadHelper.asIntValue(season['seasonNumber']);
        if (number == seasonNumber) {
          return ShowPayloadHelper.asIntValue(season['episode_count']) ??
              ShowPayloadHelper.asIntValue(season['episodeCount']) ??
              0;
        }
      }
      return 0;
    }

    final count = episodeCount(at);
    return count > 0 &&
            _current.currentEpisode >= count &&
            episodeCount(at + 1) > 0
        ? at + 1
        : at;
  }

  void _choose(EpisodeChoice choice) {
    setState(() => _choices = addChoice(_choices, choice));
  }

  Future<void> _loadEpisodes() async {
    final tmdbId = _tmdbId;
    final tmdbData = _tmdbData;
    final season = _season;
    if (tmdbId == null ||
        tmdbData == null ||
        seasonOptions(tmdbData).isEmpty ||
        hasStoredEpisodes(tmdbData, season)) {
      return;
    }
    final loadId = ++_episodesId;
    setState(() => _loadingEpisodes = true);
    try {
      final episodes = await widget.fetchSeasonEpisodes(tmdbId, season);
      if (!mounted || loadId != _episodesId) return;
      setState(() {
        if (episodes.isNotEmpty) {
          _tmdbData = withSeasonEpisodes(_tmdbData!, season, episodes);
        }
        _loadingEpisodes = false;
      });
    } catch (_) {
      // Offline or no TMDB key: the stored episode count still offers a list.
      if (mounted && loadId == _episodesId) {
        setState(() => _loadingEpisodes = false);
      }
    }
  }

  /// The latest aired episode by the stored data, which the rest of the app
  /// reads too, so episodes loaded only for this dialog cannot move it.
  ({int season, int episode})? get _latestAired =>
      ShowPayloadHelper.latestAiredEpisode(
        ShowPayloadHelper.extractTmdbData(_payload),
      );

  void _markCaughtUp() {
    final latest = _latestAired;
    final draft = _draft;
    // A position is never in the specials.
    final position = latest != null && latest.season > 0
        ? latest
        : (season: draft.currentSeason, episode: draft.currentEpisode);
    _choose(
      EpisodeChoice(
        EpisodeChoiceKind.caughtUp,
        season: position.season,
        episode: position.episode,
      ),
    );
    final changesSeason = position.season != _season;
    setState(() {
      _season = position.season;
      _seasonController.text = '${position.season}';
      _episodeController.text = '${position.episode}';
    });
    if (changesSeason) unawaited(_loadEpisodes());
  }

  /// A typed position, for a show with no seasons known.
  void _typedPosition() {
    final draft = _draft;
    _choose(
      EpisodeChoice(
        EpisodeChoiceKind.upTo,
        season: max(
          1,
          int.tryParse(_seasonController.text.trim()) ?? draft.currentSeason,
        ),
        episode: max(0, int.tryParse(_episodeController.text.trim()) ?? 0),
      ),
    );
  }

  void _save() {
    final draft = _draft;
    final marks = changedMarks(_current.marks, draft.marks);
    final moved =
        draft.currentSeason != _current.currentSeason ||
        draft.currentEpisode != _current.currentEpisode;
    final watched =
        moved || marks.any((mark) => mark.state == EpisodeMarkState.watched);
    final caughtUp = _caughtUp;
    final status = watched || caughtUp
        ? ShowStatus.afterProgress(
            status: widget.show.status,
            isArchived: widget.show.isArchived,
            moved: watched,
            caughtUp: caughtUp,
            hasAired: ShowPayloadHelper.hasAiredSeasonData(
              ShowPayloadHelper.extractTmdbData(_payload),
            ),
          )
        : widget.show.status;
    final latest = _latestAired;
    final acknowledges =
        (moved || caughtUp) &&
        latest != null &&
        !ShowPayloadHelper.isPastPosition(
          latest.season,
          latest.episode,
          currentSeason: draft.currentSeason,
          currentEpisode: draft.currentEpisode,
        );
    final service = _service.trim();
    Navigator.of(context).pop(
      UpdateProgressRequest(
        service: service.isEmpty ? null : service,
        status: status,
        payloadUpdates: {
          if (moved) ...{
            'currentSeason': draft.currentSeason,
            'currentEpisode': draft.currentEpisode,
          },
          if (acknowledges)
            'lastAcknowledgedEpisode': 'S${latest.season}E${latest.episode}',
        },
        marks: marks,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Tailwind `sm` breakpoint: below it the web pins the modal low, above
    // the navigation bar.
    final isPhone = MediaQuery.sizeOf(context).width < 640;
    final seasons = seasonOptions(_tmdbData);
    final displayedService = SourceHelper.displaySourceName(
      _service,
      widget.sources,
    );
    final showServiceHint =
        _service.isNotEmpty &&
        displayedService.isNotEmpty &&
        displayedService.toLowerCase() != _service.toLowerCase();
    final palette = MyTvPalette.of(context);

    return Dialog(
      alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
      insetPadding: EdgeInsets.fromLTRB(16, 16, 16, isPhone ? 96 : 16),
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: palette.borderStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 448),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(
                title: widget.show.title,
                onClose: () => Navigator.of(context).pop(),
              ),
              const SizedBox(height: 24),
              const _Label('Your Progress'),
              _CaughtUpButton(value: _caughtUp, onPressed: _markCaughtUp),
              const SizedBox(height: 24),
              if (seasons.isNotEmpty)
                _buildSeason(seasons)
              else
                _buildTypedPosition(),
              const SizedBox(height: 24),
              ServicePicker(
                value: _service,
                sources: widget.sources,
                suggestions: _suggestions,
                onChanged: (value) => setState(() => _service = value),
              ),
              if (showServiceHint)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text.rich(
                    TextSpan(
                      text: 'Tiles show this as ',
                      children: [
                        TextSpan(
                          text: displayedService,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: palette.textSecondary,
                          ),
                        ),
                        const TextSpan(text: '.'),
                      ],
                    ),
                    style: TextStyle(fontSize: 10, color: palette.textTertiary),
                  ),
                ),
              const SizedBox(height: 24),
              _SaveButton(onPressed: _save),
            ],
          ),
        ),
      ),
    );
  }

  TextStyle get _fieldText =>
      // A dropdown's explicit style replaces the theme's font rather than
      // merging with it, so start from the theme.
      Theme.of(context).textTheme.titleSmall!.merge(
        TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: MyTvPalette.of(context).text,
        ),
      );

  Widget _buildSeason(List<SeasonOption> seasons) {
    final episodes = episodeOptionsForSeason(_tmdbData, _season);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Label('Season'),
        DropdownButtonFormField<int>(
          isExpanded: true,
          initialValue: containsSeason(seasons, _season) ? _season : null,
          decoration: _fieldDecoration(context),
          style: _fieldText,
          items: [
            for (final season in seasons)
              DropdownMenuItem(
                value: season.number,
                child: Text(season.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) {
            if (value == null || value == _season) return;
            setState(() => _season = value);
            unawaited(_loadEpisodes());
          },
        ),
        const SizedBox(height: 6),
        _EpisodeList(
          key: ValueKey('episodes-$_season-${episodes.length}'),
          season: _season,
          episodes: episodes,
          loading: _loadingEpisodes && episodes.isEmpty,
          progress: _draft,
          onChoose: _choose,
        ),
      ],
    );
  }

  Widget _buildTypedPosition() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Label('Season'),
              TextField(
                controller: _seasonController,
                keyboardType: TextInputType.number,
                onChanged: (_) => _typedPosition(),
                textAlign: TextAlign.center,
                style: _fieldText,
                decoration: _fieldDecoration(context, hint: 'Season #'),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Label('Last Episode'),
              TextField(
                controller: _episodeController,
                keyboardType: TextInputType.number,
                onChanged: (_) => _typedPosition(),
                textAlign: TextAlign.center,
                style: _fieldText,
                decoration: _fieldDecoration(
                  context,
                  hint: 'No episodes watched',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A season's episodes, each with its state, as the web's `EpisodeList`. A
/// row says watched up to here, and its other choices are behind the dots.
/// A special cannot hold the position, so its row opens the choices instead.
class _EpisodeList extends StatefulWidget {
  const _EpisodeList({
    super.key,
    required this.season,
    required this.episodes,
    required this.loading,
    required this.progress,
    required this.onChoose,
  });

  final int season;
  final List<EpisodeOption> episodes;
  final bool loading;
  final ProgressState progress;
  final ValueChanged<EpisodeChoice> onChoose;

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  static const _rowHeight = 44.0;

  int? _open;
  ScrollController? _scroll;

  bool get _isSpecials => widget.season == 0;

  int? get _last => widget.progress.currentSeason == widget.season
      ? widget.progress.currentEpisode
      : null;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// Starts with the last episode in view, and stays put from then on.
  ScrollController _controllerFor(double height) {
    return _scroll ??= () {
      final index = widget.episodes.indexWhere(
        (episode) => episode.number == _last,
      );
      // The row "None of this season" comes first.
      final row = index < 0 ? 0 : index + (_isSpecials ? 0 : 1);
      return ScrollController(
        initialScrollOffset: max(0, row * _rowHeight - height / 3),
      );
    }();
  }

  void _toggle(int episode) {
    setState(() => _open = _open == episode ? null : episode);
  }

  void _choose(EpisodeChoiceKind kind, EpisodeOption episode) {
    widget.onChoose(
      EpisodeChoice(
        kind,
        season: widget.season,
        episode: episode.number,
        tmdbEpisodeId: episode.tmdbId,
      ),
    );
    setState(() => _open = null);
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final height = MediaQuery.sizeOf(context).height * 0.34;
    return Container(
      constraints: BoxConstraints(maxHeight: height),
      decoration: BoxDecoration(
        border: Border.all(color: palette.border, width: 2),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView(
        controller: _controllerFor(height),
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          if (!_isSpecials)
            _row(
              highlighted: _last == 0,
              onTap: () => widget.onChoose(
                EpisodeChoice(
                  EpisodeChoiceKind.upTo,
                  season: widget.season,
                  episode: 0,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(left: 40),
                child: Text(
                  'None of this season',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          if (widget.loading)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.focus,
                  ),
                ),
              ),
            ),
          for (final episode in widget.episodes) _episodeRow(episode, palette),
        ],
      ),
    );
  }

  Widget _row({
    required bool highlighted,
    required VoidCallback? onTap,
    required Widget child,
    Widget? trailing,
    Widget? below,
  }) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: highlighted ? palette.accentTint : null,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: _rowHeight - 1,
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: child,
                      ),
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          ?below,
        ],
      ),
    );
  }

  Widget _episodeRow(EpisodeOption episode, MyTvPalette palette) {
    final state = shownEpisodeState(
      widget.progress,
      widget.season,
      episode.number,
    );
    final (label, icon, color) = switch (state) {
      EpisodeMarkState.watched => ('Watched', Icons.check, palette.success),
      EpisodeMarkState.skipped => (
        'Skipped',
        Icons.remove,
        palette.warning.foreground,
      ),
      _ => ('Not watched', Icons.circle_outlined, palette.textFaint),
    };
    final isLast = _last == episode.number;
    final isOpen = _open == episode.number;
    final quiet = state == EpisodeMarkState.skipped || !episode.isAired;
    final choices = [
      if (state != EpisodeMarkState.watched)
        (EpisodeChoiceKind.watched, _isSpecials ? 'Watched' : 'Just this one'),
      if (state != EpisodeMarkState.skipped) (EpisodeChoiceKind.skip, 'Skip'),
      if (state != EpisodeMarkState.unwatched)
        (EpisodeChoiceKind.notWatched, 'Not watched'),
    ];
    final note = state == EpisodeMarkState.skipped
        ? 'SKIPPED'
        : isLast
        ? 'LAST EPISODE'
        : null;

    final content = Row(
      spacing: 8,
      children: [
        Icon(icon, size: 16, color: color, semanticLabel: label),
        SizedBox(
          width: 24,
          child: Text(
            '${episode.number}',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.textTertiary,
            ),
          ),
        ),
        Expanded(
          child: Text(
            episode.title ?? 'Episode ${episode.number}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: quiet ? palette.textTertiary : palette.text,
            ),
          ),
        ),
        if (note != null)
          Text(
            note,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: palette.textTertiary,
            ),
          ),
      ],
    );

    return _row(
      highlighted: isLast,
      onTap: _isSpecials
          ? () => _toggle(episode.number)
          : episode.isAired
          ? () => _choose(EpisodeChoiceKind.upTo, episode)
          : null,
      child: _isSpecials
          ? content
          : Tooltip(
              message: 'Watched up to here',
              excludeFromSemantics: true,
              child: content,
            ),
      trailing: IconButton(
        tooltip: 'More for episode ${episode.number}',
        onPressed: () => _toggle(episode.number),
        icon: Icon(Icons.more_horiz, size: 16, color: palette.textTertiary),
      ),
      below: isOpen
          ? Padding(
              padding: const EdgeInsets.fromLTRB(40, 0, 12, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (kind, text) in choices)
                    Material(
                      color: palette.surfaceMuted,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _choose(kind, episode),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: palette.textMedium,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            )
          : null,
    );
  }
}

InputDecoration _fieldDecoration(
  BuildContext context, {
  String? hint,
  Widget? suffixIcon,
}) {
  return myTvInputDecoration(
    context,
    hint: hint,
    inset: true,
    suffixIcon: suffixIcon,
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.onClose});

  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'UPDATE SHOW',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: palette.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: palette.textSecondary.faded(0.6),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: onClose,
          icon: Icon(Icons.close, size: 24, color: palette.textTertiary),
        ),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: MyTvPalette.of(context).textTertiary,
        ),
      ),
    );
  }
}

/// Moves the position to the latest aired episode, or with nothing known to
/// have aired, says there is nothing to watch.
class _CaughtUpButton extends StatelessWidget {
  const _CaughtUpButton({required this.value, required this.onPressed});

  final bool value;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Semantics(
      button: true,
      selected: value,
      child: Material(
        color: value ? palette.successSoft.background : palette.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              value ? 'Caught up with what has aired' : "I'm Caught Up",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: value
                    ? palette.successSoft.foreground
                    : palette.textMedium,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: palette.shadowSm,
      ),
      child: Material(
        color: palette.accent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                Icon(Icons.save_outlined, size: 20, color: palette.onAccent),
                Text(
                  'Save Changes',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: palette.onAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
