// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'season_options.dart';
import 'service_picker.dart';
import 'show_payload_helper.dart';

class UpdateProgressRequest {
  const UpdateProgressRequest({
    required this.service,
    required this.status,
    required this.payloadUpdates,
  });

  final String? service;
  final String status;
  final Map<String, Object?> payloadUpdates;
}

/// Update Progress, ported from the web `UpdateProgressModal`, and opened
/// from both Watch Now and Library.
///
/// - It opens at the show's position, except that a caught-up show with a
///   newly aired season opens at the start of that season.
/// - Caught Up moves the position to the latest aired episode. On save the
///   status follows the position whichever was chosen: at or past the
///   latest aired episode is caught up (and acknowledges that episode),
///   anything earlier is watching.
/// - Seasons come from the show's stored TMDB data, which the daily refresh
///   keeps current, so the dialog works offline; the web asks TMDB each time.
///   A season stored with only a count loads its episodes from TMDB, as the
///   web does, and keeps the count-only list if that fails.
/// - Intentional difference: an episode that has not aired cannot be picked.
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

  late int _season;
  late int _episode;
  late String _status;
  late String _service = (widget.show.service ?? '').trim();
  var _loadingEpisodes = false;
  var _episodesId = 0;

  @override
  void initState() {
    super.initState();
    final show = widget.show;
    final hasNew = ShowPayloadHelper.hasNewContent(_payload);
    _season = ShowPayloadHelper.asIntValue(_payload['currentSeason']) ?? 1;
    _episode = ShowPayloadHelper.asIntValue(_payload['currentEpisode']) ?? 0;
    if (show.status == 'caught-up' && hasNew) _startNewlyAiredSeason();

    final isCaughtUp = show.status == 'caught-up' && !hasNew;
    _status = isCaughtUp ? 'caught-up' : 'watching';
    _syncManualControllers();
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
  void _startNewlyAiredSeason() {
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

    final currentCount = episodeCount(_season);
    if (currentCount > 0 &&
        _episode >= currentCount &&
        episodeCount(_season + 1) > 0) {
      _season += 1;
      _episode = 0;
    }
  }

  void _syncManualControllers() {
    _seasonController.text = '$_season';
    _episodeController.text = '$_episode';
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
    setState(() {
      _status = 'caught-up';
      if (latest != null) {
        _season = latest.season;
        _episode = latest.episode;
        _syncManualControllers();
      }
    });
    unawaited(_loadEpisodes());
  }

  void _save(bool hasPickers) {
    if (!hasPickers) {
      _season = int.tryParse(_seasonController.text.trim()) ?? 1;
      _episode = int.tryParse(_episodeController.text.trim()) ?? 0;
    }
    final latest = _latestAired;
    var status = _status;
    if (latest != null) {
      final atOrPastLatest =
          _season > latest.season ||
          (_season == latest.season && _episode >= latest.episode);
      status = atOrPastLatest ? 'caught-up' : 'watching';
    }
    final service = _service.trim();
    Navigator.of(context).pop(
      UpdateProgressRequest(
        service: service.isEmpty ? null : service,
        status: status,
        payloadUpdates: {
          'currentSeason': _season < 1 ? 1 : _season,
          'currentEpisode': _episode < 0 ? 0 : _episode,
          if (status == 'caught-up' && latest != null)
            'lastAcknowledgedEpisode': 'S${latest.season}E${latest.episode}',
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Tailwind `sm` breakpoint: below it the web pins the modal low, above
    // the navigation bar.
    final isPhone = MediaQuery.sizeOf(context).width < 640;
    final seasons = seasonOptions(_tmdbData);
    final hasPickers = seasons.isNotEmpty;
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
              _StatusToggle(
                status: _status,
                onWatching: () => setState(() => _status = 'watching'),
                onCaughtUp: _markCaughtUp,
              ),
              const SizedBox(height: 24),
              if (_status == 'watching')
                _buildPosition(seasons, hasPickers)
              else
                const _CaughtUpBanner(),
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
              _SaveButton(onPressed: () => _save(hasPickers)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPosition(List<SeasonOption> seasons, bool hasPickers) {
    // A dropdown's explicit style replaces the theme's font rather than
    // merging with it, so start from the theme.
    final fieldText = Theme.of(context).textTheme.titleSmall!.merge(
      TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: MyTvPalette.of(context).text,
      ),
    );
    final episodes = episodeOptionsForSeason(_tmdbData, _season);

    final Widget seasonField;
    final Widget episodeField;
    if (hasPickers) {
      seasonField = DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: containsSeason(seasons, _season) ? _season : null,
        decoration: _fieldDecoration(context),
        style: fieldText,
        items: [
          for (final season in seasons)
            DropdownMenuItem(
              value: season.number,
              child: Text(season.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (value) {
          if (value == null) return;
          setState(() {
            _season = value;
            _episode = 0;
            _syncManualControllers();
          });
          unawaited(_loadEpisodes());
        },
      );
      episodeField = DropdownButtonFormField<int>(
        // Rebuilt per season so the new list's value shows.
        key: ValueKey('episodes-$_season-${episodes.length}'),
        isExpanded: true,
        initialValue: containsEpisode(episodes, _episode) ? _episode : 0,
        decoration: _fieldDecoration(
          context,
          suffixIcon: _loadingEpisodes ? const _SmallSpinner() : null,
        ),
        style: fieldText,
        items: [
          DropdownMenuItem(
            value: 0,
            child: Text(_loadingEpisodes ? '...' : 'No episodes watched'),
          ),
          for (final episode in episodes)
            DropdownMenuItem(
              value: episode.number,
              enabled: episode.isAired,
              child: Text(episode.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _loadingEpisodes
            ? null
            : (value) {
                if (value == null) return;
                setState(() {
                  _episode = value;
                  _syncManualControllers();
                });
              },
      );
    } else {
      seasonField = TextField(
        controller: _seasonController,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        style: fieldText,
        decoration: _fieldDecoration(context, hint: 'Season #'),
      );
      episodeField = TextField(
        controller: _episodeController,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        style: fieldText,
        decoration: _fieldDecoration(context, hint: 'No episodes watched'),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [const _Label('Season'), seasonField],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [const _Label('Last Episode'), episodeField],
          ),
        ),
      ],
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

/// The web's Watching / Caught Up switch: a grey track with the chosen
/// option raised in white.
class _StatusToggle extends StatelessWidget {
  const _StatusToggle({
    required this.status,
    required this.onWatching,
    required this.onCaughtUp,
  });

  final String status;
  final VoidCallback onWatching;
  final VoidCallback onCaughtUp;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    Widget option(String label, bool selected, VoidCallback onTap) {
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          // The shadow sits behind the white fill; painted with `Ink` it
          // would draw over the fill and grey it.
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected ? palette.segmentSelected : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              boxShadow: selected ? palette.shadowSm : null,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: selected ? palette.text : palette.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        spacing: 4,
        children: [
          option('Watching', status == 'watching', onWatching),
          option('Caught Up', status == 'caught-up', onCaughtUp),
        ],
      ),
    );
  }
}

class _CaughtUpBanner extends StatelessWidget {
  const _CaughtUpBanner();

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final tint = palette.successSoft;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tint.background,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tint.border!),
      ),
      child: Column(
        children: [
          Text(
            'Status: Caught Up',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: tint.foreground,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Watching flow will resume when new episodes air.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: palette.success),
          ),
        ],
      ),
    );
  }
}

class _SmallSpinner extends StatelessWidget {
  const _SmallSpinner();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: MyTvPalette.of(context).focus,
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
