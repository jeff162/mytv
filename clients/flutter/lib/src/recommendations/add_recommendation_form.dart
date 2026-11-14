// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../shows/show_payload_helper.dart';
import '../theme/mytv_theme.dart';
import '../tmdb/tmdb_models.dart';

/// A recommendation to save, from [AddRecommendationForm].
class RecommendationDraft {
  const RecommendationDraft({
    required this.title,
    required this.recommender,
    required this.service,
    required this.notes,
    this.tmdbId,
    this.posterUrl,
  });

  final String title;
  final String? recommender;
  final String? service;
  final String? notes;

  /// From the picked suggestion, if the title was not edited after.
  final int? tmdbId;
  final String? posterUrl;
}

/// The web `RecList` add form, which opens in the page under the header:
/// title with show suggestions as you type, who recommended it (friends'
/// names offered), an optional service, and notes.
///
/// Picking a suggestion fills in the title and keeps the show's TMDB id and
/// poster, as on the web; editing the title afterwards drops them.
class AddRecommendationForm extends StatefulWidget {
  const AddRecommendationForm({
    super.key,
    required this.friendNames,
    required this.searchShows,
    required this.onSave,
  });

  final List<String> friendNames;
  final Future<List<TmdbSearchResult>> Function(String query) searchShows;

  /// Saves the recommendation; the page closes the form once it completes.
  final Future<void> Function(RecommendationDraft draft) onSave;

  @override
  State<AddRecommendationForm> createState() => _AddRecommendationFormState();
}

class _AddRecommendationFormState extends State<AddRecommendationForm> {
  /// The web waits this long after typing stops before searching, and needs
  /// at least [_minSearchLength] characters.
  static const _searchDelay = Duration(milliseconds: 400);
  static const _minSearchLength = 3;
  static const _maxSuggestions = 5;

  final _titleController = TextEditingController();
  final _recommenderController = TextEditingController();
  final _serviceController = TextEditingController();
  final _notesController = TextEditingController();
  final _titleFocus = FocusNode();
  final _recommenderFocus = FocusNode();
  final _suggestionsLink = LayerLink();
  final _suggestionsPortal = OverlayPortalController();

  Timer? _searchTimer;
  int _searchId = 0;
  List<TmdbSearchResult> _suggestions = const [];

  /// Set when a suggestion is picked, so filling in its title does not search
  /// again; typing clears it.
  TmdbSearchResult? _picked;
  bool get _suggestionPicked => _picked != null;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(_updateSuggestionsVisibility);
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _titleController.dispose();
    _recommenderController.dispose();
    _serviceController.dispose();
    _notesController.dispose();
    _titleFocus.dispose();
    _recommenderFocus.dispose();
    super.dispose();
  }

  void _onTitleChanged(String _) {
    _picked = null;
    _searchTimer?.cancel();
    _searchTimer = Timer(_searchDelay, _search);
  }

  Future<void> _search() async {
    final query = _titleController.text.trim();
    final searchId = ++_searchId;
    if (_suggestionPicked || query.length < _minSearchLength) {
      _setSuggestions(const []);
      return;
    }
    try {
      final results = await widget.searchShows(query);
      if (mounted && searchId == _searchId && !_suggestionPicked) {
        _setSuggestions(results);
      }
    } catch (_) {
      // The web drops a failed search silently; the title can still be typed.
    }
  }

  void _setSuggestions(List<TmdbSearchResult> results) {
    setState(() => _suggestions = results.take(_maxSuggestions).toList());
    _updateSuggestionsVisibility();
  }

  void _updateSuggestionsVisibility() {
    final show =
        _titleFocus.hasFocus && !_suggestionPicked && _suggestions.isNotEmpty;
    if (show) {
      _suggestionsPortal.show();
    } else {
      _suggestionsPortal.hide();
    }
  }

  void _pickSuggestion(TmdbSearchResult result) {
    _searchTimer?.cancel();
    _picked = result;
    _titleController.text = result.title;
    _updateSuggestionsVisibility();
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    // The web's title field is required, so the browser keeps the user on it.
    if (title.isEmpty) {
      _titleFocus.requestFocus();
      return;
    }
    String? optional(TextEditingController controller) {
      final text = controller.text.trim();
      return text.isEmpty ? null : text;
    }

    setState(() => _saving = true);
    try {
      await widget.onSave(
        RecommendationDraft(
          title: title,
          recommender: optional(_recommenderController),
          service: optional(_serviceController),
          notes: optional(_notesController),
          tmdbId: _picked?.tmdbId,
          posterUrl: _fullSizePosterUrl(_picked?.posterUrl),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceInset,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.borderStrong),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildTitleField(),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildRecommenderField()),
                const SizedBox(width: 8),
                Expanded(
                  child: _FormInput(
                    controller: _serviceController,
                    hint: 'Service (optional)',
                    label: 'Streaming service (optional)',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 80,
              child: _FormInput(
                controller: _notesController,
                hint: 'Notes...',
                label: 'Notes',
                multiline: true,
              ),
            ),
            const SizedBox(height: 12),
            _SaveButton(saving: _saving, onPressed: () => unawaited(_save())),
          ],
        ),
      ),
    );
  }

  Widget _buildTitleField() {
    return OverlayPortal(
      controller: _suggestionsPortal,
      overlayChildBuilder: (context) => CompositedTransformFollower(
        link: _suggestionsLink,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomLeft,
        offset: const Offset(0, 8),
        child: Align(alignment: Alignment.topLeft, child: _buildSuggestions()),
      ),
      child: CompositedTransformTarget(
        link: _suggestionsLink,
        child: _FormInput(
          controller: _titleController,
          focusNode: _titleFocus,
          hint: 'Show Title',
          label: 'Show title',
          autofocus: true,
          onChanged: _onTitleChanged,
        ),
      ),
    );
  }

  Widget _buildSuggestions() {
    // Counted as part of the title field, so tapping a suggestion does not
    // first take focus away and close the list (the web's `onMouseDown`
    // preventDefault).
    final palette = MyTvPalette.of(context);
    return TextFieldTapRegion(
      child: Container(
        width: _suggestionsWidth(),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: _shadowXl,
        ),
        child: Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: palette.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: _suggestions.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: palette.surfaceInset),
              itemBuilder: (context, index) {
                final result = _suggestions[index];
                return _SuggestionRow(
                  result: result,
                  onTap: () => _pickSuggestion(result),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  double _suggestionsWidth() {
    final box = context.findRenderObject() as RenderBox?;
    // The form's padding is 16 on each side; the list spans the title field.
    return box == null || !box.hasSize ? 300 : box.size.width - 32;
  }

  Widget _buildRecommenderField() {
    // The web offers friends' names through a browser `datalist`: matches by
    // what has been typed anywhere in the name, ignoring case.
    return RawAutocomplete<String>(
      textEditingController: _recommenderController,
      focusNode: _recommenderFocus,
      optionsBuilder: (value) {
        final typed = value.text.trim().toLowerCase();
        return widget.friendNames.where(
          (name) => name.toLowerCase().contains(typed) && name != value.text,
        );
      },
      fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
          _FormInput(
            controller: controller,
            focusNode: focusNode,
            hint: 'Recommended by',
            label: 'Recommended by',
          ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: _shadowXl,
          ),
          child: Material(
            color: MyTvPalette.of(context).surface,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200, maxWidth: 240),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  for (final name in options)
                    InkWell(
                      onTap: () => onSelected(name),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Text(
                          name,
                          style: TextStyle(
                            fontSize: 14,
                            color: MyTvPalette.of(context).text,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Suggestions carry a thumbnail-sized poster. The web's
/// `fullSizePosterUrl` explains why the saved one is full size.
String? _fullSizePosterUrl(String? thumbnailUrl) => thumbnailUrl == null
    ? null
    : ShowPayloadHelper.withTmdbImageSize(thumbnailUrl, 'w500');

/// Tailwind `shadow-xl`, the web's dropdown shadow. Material elevation is
/// much heavier.
const _shadowXl = <BoxShadow>[
  BoxShadow(
    color: Color(0x1A000000),
    offset: Offset(0, 20),
    blurRadius: 25,
    spreadRadius: -5,
  ),
  BoxShadow(
    color: Color(0x1A000000),
    offset: Offset(0, 8),
    blurRadius: 10,
    spreadRadius: -6,
  ),
];

class _FormInput extends StatelessWidget {
  const _FormInput({
    required this.controller,
    required this.hint,
    required this.label,
    this.focusNode,
    this.autofocus = false,
    this.multiline = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;

  /// The accessible name, the web's `aria-label`.
  final String label;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool multiline;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus,
        onChanged: onChanged,
        maxLines: multiline ? null : 1,
        expands: multiline,
        textAlignVertical: multiline ? TextAlignVertical.top : null,
        keyboardType: multiline ? TextInputType.multiline : null,
        style: TextStyle(fontSize: 16, color: MyTvPalette.of(context).text),
        decoration: myTvInputDecoration(
          context,
          hint: hint,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
        ),
      ),
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.result, required this.onTap});

  final TmdbSearchResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final posterUrl = result.posterUrl;
    final palette = MyTvPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                width: 32,
                height: 48,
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
                  Text(
                    result.year ?? '',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: palette.textSecondary,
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

/// The web's full-width `bg-indigo-600 shadow-md` save button.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.saving, required this.onPressed});

  final bool saving;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1A000000),
            offset: Offset(0, 4),
            blurRadius: 6,
            spreadRadius: -1,
          ),
          BoxShadow(
            color: Color(0x1A000000),
            offset: Offset(0, 2),
            blurRadius: 4,
            spreadRadius: -2,
          ),
        ],
      ),
      child: Material(
        color: palette.accent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: saving ? null : onPressed,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              'Save Recommendation',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: palette.onAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
