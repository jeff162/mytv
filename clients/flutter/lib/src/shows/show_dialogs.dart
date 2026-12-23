// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../device/native_share.dart';
import '../local/local_models.dart';
import '../recommendations/recommended_by_field.dart';
import '../recommendations/recommender_rows.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'movie_availability.dart';
import 'service_picker.dart';
import 'show_payload_helper.dart';
import 'show_rating.dart';
import 'title_identity.dart';

const _showStatusOptions = <String>[
  'want-to-watch',
  'watching',
  'caught-up',
  'archived',
  'completed',
];

class EditShowRequest {
  const EditShowRequest({
    required this.title,
    required this.service,
    required this.status,
  });

  final String title;
  final String? service;
  final String status;
}

class ArchiveShowRequest {
  const ArchiveShowRequest({
    required this.status,
    required this.isArchived,
    required this.service,
    required this.payloadUpdates,
    this.recommenders,
  });

  final String status;
  final bool isArchived;

  /// The show's service after the dialog: where a movie was watched when
  /// the dialog asked, otherwise the service it already had.
  final String? service;
  final Map<String, Object?> payloadUpdates;

  /// Who recommended the show, as the dialog left the list; null when the
  /// dialog had no "Recommended by" field.
  final List<RecommenderEntry>? recommenders;
}

Future<EditShowRequest?> showEditShowDialog({
  required BuildContext context,
  required LocalShow show,
}) async {
  final titleController = TextEditingController(text: show.title);
  final serviceController = TextEditingController(text: show.service ?? '');
  var selectedStatus = _showStatusOptions.contains(show.status)
      ? show.status
      : 'watching';

  final request = await showDialog<EditShowRequest>(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Edit Show'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Title',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: serviceController,
                    decoration: const InputDecoration(
                      labelText: 'Service (optional)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedStatus,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(),
                    ),
                    items: _showStatusOptions.map((status) {
                      return DropdownMenuItem(
                        value: status,
                        child: Text(status.replaceAll('-', ' ')),
                      );
                    }).toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setDialogState(() {
                        selectedStatus = value;
                      });
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final title = titleController.text.trim();
                  final service = serviceController.text.trim();
                  if (title.isEmpty) {
                    return;
                  }
                  Navigator.of(context).pop(
                    EditShowRequest(
                      title: title,
                      service: service.isEmpty ? null : service,
                      status: selectedStatus,
                    ),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      );
    },
  );

  _disposeControllersAfterRouteTransition([titleController, serviceController]);

  return request;
}

/// Archive / Notes dialog, ported from the web `ArchiveModal`. No rating is
/// required, because the dialog is also where notes go on a show not yet
/// finished. On a phone it sits near the bottom, above the navigation bar,
/// like the web's mobile sheet.
Future<ArchiveShowRequest?> showArchiveShowDialog({
  required BuildContext context,
  required LocalShow show,
  required bool reviewOnly,
  RecommendedByContext? recommendedBy,
  List<RecommenderEntry> recommenders = const [],
  List<LocalSource> sources = const [],
  VoidCallback? onDelete,
}) {
  return showDialog<ArchiveShowRequest>(
    context: context,
    // The web modal only closes from its X, so a stray tap outside does not
    // throw away a half-written review.
    barrierDismissible: false,
    barrierColor: MyTvColors.zinc900.withValues(alpha: 0.4),
    builder: (context) => _ArchiveShowDialog(
      show: show,
      reviewOnly: reviewOnly,
      recommendedBy: recommendedBy,
      recommenders: recommenders,
      sources: sources,
      onDelete: onDelete,
    ),
  );
}

class _ArchiveShowDialog extends StatefulWidget {
  const _ArchiveShowDialog({
    required this.show,
    required this.reviewOnly,
    required this.recommendedBy,
    required this.recommenders,
    required this.sources,
    required this.onDelete,
  });

  final LocalShow show;
  final bool reviewOnly;
  final RecommendedByContext? recommendedBy;
  final List<RecommenderEntry> recommenders;

  /// The profile's sources, for a movie's "Watched on" field.
  final List<LocalSource> sources;

  /// Deletes the show, for a movie not yet watched (see [_offersDelete]).
  final VoidCallback? onDelete;

  @override
  State<_ArchiveShowDialog> createState() => _ArchiveShowDialogState();
}

class _ArchiveShowDialogState extends State<_ArchiveShowDialog> {
  late final Map<String, Object?> _payload;
  late int _rating;
  late bool _suggestToOthers;
  late final TextEditingController _comments;
  late List<RecommenderEntry> _recommenders = widget.recommenders;
  final _recommendedByKey = GlobalKey<RecommendedByFieldState>();
  bool _copied = false;
  Timer? _copiedTimer;
  bool _confirmingDelete = false;
  Timer? _confirmDeleteTimer;
  late final ({List<String> matches, String? prefill}) _watchedOnOptions;
  late String _watchedOn;

  bool get _isMovie =>
      ShowPayloadHelper.mediaTypeOf(_payload) == MediaType.movie;

  /// A movie being watched, or already watched, records where it was
  /// watched as its service, as in the web's `ArchiveModal`. Until then its
  /// availability is worked out from its providers, so a movie not yet
  /// watched has no such field.
  bool get _asksWatchedOn =>
      _isMovie && (!widget.reviewOnly || widget.show.isArchived);

  String get _noun => _isMovie ? 'movie' : 'show';

  /// A movie not yet watched is only on Watch Now, whose cards have no
  /// delete rail, so its Delete is here (ui-patterns.md → Show card
  /// actions), as in the web's `ArchiveModal`. Shows, and watched movies,
  /// are deleted from their Library card instead.
  bool get _offersDelete =>
      widget.onDelete != null &&
      widget.reviewOnly &&
      _isMovie &&
      !widget.show.isArchived;

  void _delete() {
    _confirmDeleteTimer?.cancel();
    if (!_confirmingDelete) {
      setState(() => _confirmingDelete = true);
      _confirmDeleteTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _confirmingDelete = false);
      });
      return;
    }
    Navigator.of(context).pop();
    widget.onDelete!();
  }

  @override
  void initState() {
    super.initState();
    _payload = ShowPayloadHelper.decodeObjectMap(widget.show.rawJson);
    _rating = ShowPayloadHelper.asIntValue(_payload['rating']) ?? 0;
    _suggestToOthers =
        ShowPayloadHelper.asBoolValue(_payload['suggestToOthers']) ?? false;
    _comments = TextEditingController(
      text: ShowPayloadHelper.asStringValue(_payload['comments']) ?? '',
    );
    final tmdbData = _payload['tmdbData'];
    _watchedOnOptions = MovieAvailabilityRules.watchedOnSuggestions(
      tmdbData is Map ? tmdbData.cast<String, Object?>() : null,
      widget.sources,
    );
    // Watching it starts from the one source it is included on; a review of
    // one watched before this was recorded starts empty rather than
    // guessing.
    _watchedOn =
        widget.show.service ??
        (widget.reviewOnly ? null : _watchedOnOptions.prefill) ??
        '';
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _confirmDeleteTimer?.cancel();
    _comments.dispose();
    super.dispose();
  }

  /// Blank notes are null, as Accept and Add Title store them. A box left
  /// blank keeps a blank value already stored (such as an older `""`), so
  /// the sync diff sees no change and does not send null over notes written
  /// on another device since this copy was synced.
  Object? _commentsToSave() {
    final text = _comments.text;
    if (text.trim().isNotEmpty) return text;
    final stored = _payload['comments'];
    final storedText = ShowPayloadHelper.asStringValue(stored) ?? '';
    return storedText.trim().isEmpty ? stored : null;
  }

  void _save() {
    final show = widget.show;
    final reviewOnly = widget.reviewOnly;
    final status = reviewOnly
        ? show.status
        : ShowPayloadHelper.isFullyWatched(_payload)
        ? 'completed'
        : 'archived';
    final recommenders =
        _recommendedByKey.currentState?.commitTyped() ?? _recommenders;
    Navigator.of(context).pop(
      ArchiveShowRequest(
        status: status,
        isArchived: reviewOnly ? show.isArchived : true,
        service: _asksWatchedOn
            ? SourceHelper.normalizeOptionalValue(_watchedOn)
            : show.service,
        payloadUpdates: {
          'rating': _rating,
          'suggestToOthers': _suggestToOthers,
          'comments': _commentsToSave(),
        },
        recommenders: widget.recommendedBy == null ? null : recommenders,
      ),
    );
  }

  /// Shares a short review in the web's wording: through the device's
  /// share sheet where there is one, otherwise by copying it.
  Future<void> _share(BuildContext anchor) async {
    final finished = !widget.reviewOnly || widget.show.isArchived;
    final label = ratingLabel(_rating);
    final text = [
      '${_isMovie ? '🎬' : '📺'} ${finished ? 'Just finished' : 'Reviewing'}: ${widget.show.title}',
      if (label != null) 'Rating: ${'⭐' * _rating} $label',
      '"${_comments.text}"',
      '',
      'Shared via MyTV',
    ].join('\n');
    if (nativeShareAvailable && await shareTextNatively(text, anchor: anchor)) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final show = widget.show;
    final reviewOnly = widget.reviewOnly;
    // Tailwind `sm` breakpoint: below it the web pins the modal low.
    final isPhone = MediaQuery.sizeOf(context).width < 640;
    final palette = MyTvPalette.of(context);
    final labelStyle = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      letterSpacing: 1,
      color: palette.textTertiary,
    );

    return Dialog(
      alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
      insetPadding: EdgeInsets.fromLTRB(16, 16, 16, isPhone ? 96 : 16),
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 384),
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 80,
                      height: 80,
                      alignment: Alignment.center,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: palette.accentTint,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: palette.accentBorder),
                      ),
                      child: reviewOnly
                          ? const Icon(
                              Icons.star_rounded,
                              size: 36,
                              color: MyTvColors.yellow500,
                            )
                          : Icon(
                              Icons.archive_outlined,
                              size: 32,
                              color: palette.onAccentTint,
                            ),
                    ),
                  ),
                  Text(
                    reviewOnly ? 'Notes & Review' : 'Archive "${show.title}"',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      height: 1.33,
                      fontWeight: FontWeight.w700,
                      fontStyle: FontStyle.italic,
                      letterSpacing: -0.6,
                      color: palette.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    reviewOnly
                        ? show.title
                        : 'Review and move to your collection',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 32),
                  if (_asksWatchedOn) ...[
                    ServicePicker(
                      label: 'Watched on',
                      value: _watchedOn,
                      onChanged: (value) => setState(() => _watchedOn = value),
                      sources: widget.sources,
                      suggestions: ServiceSuggestions(
                        matches: _watchedOnOptions.matches,
                        hint: null,
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                  if (widget.recommendedBy case final data?) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text('RECOMMENDED BY', style: labelStyle),
                    ),
                    const SizedBox(height: 8),
                    RecommendedByField(
                      key: _recommendedByKey,
                      entries: _recommenders,
                      onChanged: (next) => setState(() => _recommenders = next),
                      data: data,
                      excludeKind: 'show',
                      excludeId: show.id,
                    ),
                    const SizedBox(height: 24),
                  ],
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('RATING', style: labelStyle),
                  ),
                  const SizedBox(height: 12),
                  // The current rating's star clears it, so a rating added
                  // by mistake can be taken back.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        for (var value = 1; value <= maxRating; value++) ...[
                          if (value > 1) const SizedBox(width: 12),
                          _RatingStar(
                            filled: value <= _rating,
                            selected: value == _rating,
                            label:
                                '$value of $maxRating: ${ratingLabel(value)}',
                            onTap: () => setState(
                              () => _rating = nextRating(_rating, value),
                            ),
                          ),
                        ],
                        const SizedBox(width: 16),
                        Text(
                          ratingLabel(_rating) ?? 'Not rated',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _SuggestToOthersSwitch(
                    noun: _noun,
                    value: _suggestToOthers,
                    onChanged: (value) =>
                        setState(() => _suggestToOthers = value),
                  ),
                  const SizedBox(height: 24),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('REVIEW / FINAL THOUGHTS', style: labelStyle),
                  ),
                  const SizedBox(height: 8),
                  // The web pins the comment icon at the top left of the box,
                  // which a Material prefix icon (vertically centered) cannot.
                  Stack(
                    children: [
                      TextField(
                        controller: _comments,
                        minLines: 4,
                        maxLines: 4,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: palette.text,
                        ),
                        decoration: InputDecoration(
                          hintText: 'What did you think of the $_noun?',
                          hintStyle: TextStyle(color: palette.textTertiary),
                          filled: true,
                          fillColor: palette.surfaceInset,
                          contentPadding: const EdgeInsets.fromLTRB(
                            48,
                            12,
                            16,
                            12,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide(
                              color: palette.border,
                              width: 2,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide(
                              color: palette.focus,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 16,
                        top: 16,
                        child: Icon(
                          Icons.chat_bubble_outline,
                          size: 18,
                          color: palette.textFaint,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  // Intrinsic height so the share button matches Save.
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: _save,
                            style: FilledButton.styleFrom(
                              backgroundColor: palette.inverse,
                              foregroundColor: palette.onInverse,
                              disabledBackgroundColor: palette.inverse.faded(
                                0.5,
                              ),
                              disabledForegroundColor: palette.onInverse.faded(
                                0.5,
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              // Extend the theme's button text so it keeps
                              // the app font.
                              textStyle: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                            child: Text(
                              reviewOnly
                                  ? 'Save'
                                  : show.isArchived
                                  ? 'Update Archive'
                                  : _isMovie
                                  ? 'Archive Movie'
                                  : 'Archive Show',
                            ),
                          ),
                        ),
                        if (show.isArchived || reviewOnly) ...[
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 64,
                            child: Material(
                              color: palette.surfaceMuted,
                              borderRadius: BorderRadius.circular(16),
                              child: Builder(
                                builder: (anchor) => InkWell(
                                  onTap: () => _share(anchor),
                                  borderRadius: BorderRadius.circular(16),
                                  child: Tooltip(
                                    message: nativeShareAvailable
                                        ? 'Share review'
                                        : 'Copy review to share',
                                    child: Icon(
                                      _copied
                                          ? Icons.check
                                          : Icons.share_outlined,
                                      size: 20,
                                      color: _copied
                                          ? palette.success
                                          : palette.text,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_offersDelete) ...[
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _delete,
                      style: TextButton.styleFrom(
                        backgroundColor: _confirmingDelete
                            ? palette.danger
                            : Colors.transparent,
                        foregroundColor: _confirmingDelete
                            ? palette.onDanger
                            : palette.textTertiary,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: Text(
                        _confirmingDelete
                            ? 'Tap again to delete'
                            : 'Delete movie',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              top: 24,
              right: 24,
              child: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
                color: palette.textTertiary,
                padding: const EdgeInsets.all(8),
                constraints: const BoxConstraints(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A 32px rating star; filled stars carry the web's soft yellow glow.
class _RatingStar extends StatelessWidget {
  const _RatingStar({
    required this.filled,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final bool filled;

  /// This star is the current rating, so tapping it clears the rating.
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Icon(
          filled ? Icons.star_rounded : Icons.star_border_rounded,
          size: 36,
          color: filled
              ? MyTvColors.yellow400
              : MyTvPalette.of(context).borderStrong,
          shadows: filled
              ? [
                  Shadow(
                    color: MyTvColors.yellow400.withValues(alpha: 0.35),
                    blurRadius: 12,
                  ),
                ]
              : null,
        ),
      ),
    );
  }
}

/// "Suggest to others", laid out like Add Show's "I'm caught up" switch.
class _SuggestToOthersSwitch extends StatelessWidget {
  const _SuggestToOthersSwitch({
    required this.value,
    required this.onChanged,
    required this.noun,
  });

  final bool value;

  /// "show" or "movie".
  final String noun;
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
                    'SUGGEST TO OTHERS',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: palette.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "I'd pass this $noun on to friends",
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

void _disposeControllersAfterRouteTransition(
  List<TextEditingController> controllers,
) {
  Future<void>.delayed(const Duration(milliseconds: 300), () {
    for (final controller in controllers) {
      controller.dispose();
    }
  });
}
