// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../home/page_header.dart';
import '../local/local_models.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import '../tmdb/tmdb_failure_message.dart';
import '../tmdb/tmdb_models.dart';
import 'service_picker.dart';
import 'show_payload_helper.dart';
import 'title_identity.dart';
import 'title_match.dart';
import 'tmdb_title_widgets.dart';

/// The title picked, and for a show that had no service, the one chosen.
typedef TmdbMatch = ({TmdbShowBundle bundle, String? service});

/// Find on TMDB, as the web's `FindOnTmdbModal.tsx`, which has the rules:
/// the search opens on [title] and lists only titles of [mediaType], one the
/// profile has already ([takenLabel]) can't be picked, and what is picked is
/// shown with what it changes before it is saved. The caller saves it.
///
/// [show] is the show being matched, or null for a recommendation.
Future<TmdbMatch?> showFindOnTmdbDialog({
  required BuildContext context,
  required String title,
  required MediaType mediaType,
  required Future<List<TmdbSearchResult>> Function(String query) search,
  required TmdbBundleFetcher fetchBundle,
  required String? Function(TmdbSearchResult result) takenLabel,
  LocalShow? show,
  List<LocalSource> sources = const [],
}) => showDialog<TmdbMatch>(
  context: context,
  builder: (context) => _FindOnTmdbDialog(
    title: title,
    mediaType: mediaType,
    search: search,
    fetchBundle: fetchBundle,
    takenLabel: takenLabel,
    show: show,
    sources: sources,
  ),
);

/// Opens Find on TMDB from a card or Update Progress, for a title with no
/// TMDB id.
class FindOnTmdbLink extends StatelessWidget {
  const FindOnTmdbLink({
    super.key,
    required this.onTap,
    this.label = 'Find on TMDB',
    this.prominent = false,
  });

  final VoidCallback onTap;
  final String label;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final color = prominent ? palette.accent : palette.textTertiary;
    final size = prominent ? 12.0 : 10.0;
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          // Vertical padding widens the tap target without moving the text.
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search, size: size, color: color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: size,
                    height: 1.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FindOnTmdbDialog extends StatefulWidget {
  const _FindOnTmdbDialog({
    required this.title,
    required this.mediaType,
    required this.search,
    required this.fetchBundle,
    required this.takenLabel,
    required this.show,
    required this.sources,
  });

  final String title;
  final MediaType mediaType;
  final Future<List<TmdbSearchResult>> Function(String query) search;
  final TmdbBundleFetcher fetchBundle;
  final String? Function(TmdbSearchResult result) takenLabel;
  final LocalShow? show;
  final List<LocalSource> sources;

  @override
  State<_FindOnTmdbDialog> createState() => _FindOnTmdbDialogState();
}

class _FindOnTmdbDialogState extends State<_FindOnTmdbDialog> {
  late final _query = TextEditingController(text: widget.title);
  Timer? _searchTimer;
  var _searchId = 0;

  /// Null until a search has been answered.
  List<TmdbSearchResult>? _results;
  String? _error;
  var _loading = false;

  TmdbShowBundle? _picked;
  var _suggestions = ServiceSuggestions.none;
  var _service = '';

  bool get _isMovie => widget.mediaType == MediaType.movie;

  bool get _asksForService =>
      widget.show != null &&
      !_isMovie &&
      (widget.show!.service ?? '').trim().isEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_search(widget.title.trim()));
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _searchTimer?.cancel();
    _searchId++;
    final query = value.trim();
    setState(() {
      _results = null;
      _error = null;
    });
    if (query.isEmpty) return;
    _searchTimer = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(_search(query)),
    );
  }

  Future<void> _search(String query) async {
    final searchId = ++_searchId;
    List<TmdbSearchResult>? results;
    String? error;
    try {
      results = [
        for (final result in await widget.search(query))
          if (result.mediaType == widget.mediaType) result,
      ];
    } catch (e) {
      error = tmdbFailureMessage(e);
    }
    if (!mounted || searchId != _searchId) return;
    setState(() {
      _results = results;
      _error = error;
    });
  }

  Future<void> _pick(TmdbSearchResult result) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bundle = await widget.fetchBundle(result.mediaType, result.tmdbId);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _picked = bundle;
        _suggestions = _asksForService
            ? SourceHelper.suggestServices(bundle.rawDetails, widget.sources)
            : ServiceSuggestions.none;
        _service = _suggestions.single ?? '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = tmdbFailureMessage(e);
      });
    }
  }

  void _save(TmdbShowBundle bundle) {
    final service = _service.trim();
    Navigator.of(
      context,
    ).pop((bundle: bundle, service: service.isEmpty ? null : service));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Tailwind `sm` breakpoint: below it the web's modal sits at the bottom.
    final isPhone = size.width < 640;
    final palette = MyTvPalette.of(context);
    final picked = _picked;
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
                title: 'Find on TMDB',
                subtitle: widget.title,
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
                  child: picked == null
                      ? _buildSearch(palette)
                      : _buildPicked(palette, picked),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearch(MyTvPalette palette) {
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _onQueryChanged,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: palette.text,
          ),
          decoration: myTvInputDecoration(
            context,
            hint: 'Title...',
            inset: true,
            radius: 16,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 14,
            ),
          ),
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              error,
              style: TextStyle(fontSize: 12, color: palette.danger),
            ),
          ),
        if (results != null && results.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'No ${_isMovie ? 'movies' : 'shows'} found. '
              'Try another spelling.',
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                color: palette.textSecondary,
              ),
            ),
          ),
        if (results != null && results.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Opacity(
              opacity: _loading ? 0.5 : 1,
              child: Material(
                color: palette.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: palette.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (index, result) in results.indexed) ...[
                      if (index > 0)
                        Divider(height: 1, color: palette.surfaceInset),
                      TmdbResultRow(
                        result: result,
                        taken: widget.takenLabel(result),
                        onTap: () => unawaited(_pick(result)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPicked(MyTvPalette palette, TmdbShowBundle picked) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TmdbTitleSummary(
          title: picked.title ?? widget.title,
          mediaType: widget.mediaType,
          year: TmdbShowSummary.fromDetails(picked.rawDetails).year,
          overview: ShowPayloadHelper.asStringValue(
            picked.rawDetails['overview'],
          ),
          posterUrl: picked.posterUrl,
        ),
        const SizedBox(height: 16),
        ..._buildWhatStays(palette, picked),
        if (_asksForService) ...[
          const SizedBox(height: 16),
          ServicePicker(
            value: _service,
            sources: widget.sources,
            suggestions: _suggestions,
            onChanged: (value) => setState(() => _service = value),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            TextButton(
              onPressed: () => setState(() => _picked = null),
              child: Text(
                'Back',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () => _save(picked),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Text(
                  'Use This Title',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _buildWhatStays(MyTvPalette palette, TmdbShowBundle picked) {
    Widget note(String text) => Text(
      text,
      style: TextStyle(fontSize: 12, height: 1.6, color: palette.textMedium),
    );
    final show = widget.show;
    if (show == null) {
      return [note('Who recommended it and the notes stay.')];
    }
    if (_isMovie) return [note('Your rating and notes stay.')];
    final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    // The show as saving would leave it.
    final matched = {...payload, ...matchedShowUpdates(payload, picked)};
    final listed = isPositionListed(matched);
    final upNext = ShowPayloadHelper.nextEpisodeLabel(matched);
    return [
      note(
        'Your progress (${ShowPayloadHelper.lastWatchedEpisodeLabel(matched)}), '
        'rating and notes stay.'
        '${listed && upNext != null ? ' Up Next: $upNext.' : ''}',
      ),
      if (!listed)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            "TMDB doesn't list the episode you're at. "
            'Set it in Update Progress afterwards.',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: palette.caution.foreground,
            ),
          ),
        ),
    ];
  }
}
