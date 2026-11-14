// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../device/native_share.dart';
import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import 'show_payload_helper.dart';

const _showStatusOptions = <String>[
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
    required this.payloadUpdates,
  });

  final String status;
  final bool isArchived;
  final Map<String, Object?> payloadUpdates;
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

/// Archive / Review dialog, ported from the web `ArchiveModal`. A rating is
/// required to save a review but optional when archiving, because the point
/// of archiving is to move the show off the active list. On a phone it sits
/// near the bottom, above the navigation bar, like the web's mobile sheet.
Future<ArchiveShowRequest?> showArchiveShowDialog({
  required BuildContext context,
  required LocalShow show,
  required bool reviewOnly,
}) {
  return showDialog<ArchiveShowRequest>(
    context: context,
    // The web modal only closes from its X, so a stray tap outside does not
    // throw away a half-written review.
    barrierDismissible: false,
    barrierColor: MyTvColors.zinc900.withValues(alpha: 0.4),
    builder: (context) =>
        _ArchiveShowDialog(show: show, reviewOnly: reviewOnly),
  );
}

class _ArchiveShowDialog extends StatefulWidget {
  const _ArchiveShowDialog({required this.show, required this.reviewOnly});

  final LocalShow show;
  final bool reviewOnly;

  @override
  State<_ArchiveShowDialog> createState() => _ArchiveShowDialogState();
}

class _ArchiveShowDialogState extends State<_ArchiveShowDialog> {
  late final Map<String, Object?> _payload;
  late int _rating;
  late final TextEditingController _comments;
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void initState() {
    super.initState();
    _payload = ShowPayloadHelper.decodeObjectMap(widget.show.rawJson);
    _rating = ShowPayloadHelper.asIntValue(_payload['rating']) ?? 0;
    _comments = TextEditingController(
      text: ShowPayloadHelper.asStringValue(_payload['comments']) ?? '',
    );
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _comments.dispose();
    super.dispose();
  }

  void _save() {
    final show = widget.show;
    final reviewOnly = widget.reviewOnly;
    final status = reviewOnly
        ? show.status
        : ShowPayloadHelper.isFullyWatched(_payload)
        ? 'completed'
        : 'archived';
    Navigator.of(context).pop(
      ArchiveShowRequest(
        status: status,
        isArchived: reviewOnly ? show.isArchived : true,
        payloadUpdates: {'rating': _rating, 'comments': _comments.text.trim()},
      ),
    );
  }

  /// Shares a short review in the web's wording: through the device's
  /// share sheet where there is one, otherwise by copying it.
  Future<void> _share(BuildContext anchor) async {
    final finished = !widget.reviewOnly || widget.show.isArchived;
    final text =
        '📺 ${finished ? 'Just finished' : 'Reviewing'}: ${widget.show.title}\n'
        'Rating: ${'⭐' * _rating}\n'
        '"${_comments.text}"\n\n'
        'Shared via MyTV';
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
                    '${reviewOnly ? 'Review' : 'Archive'} "${show.title}"',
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
                        ? 'Share your thoughts on this show'
                        : 'Review and move to your collection',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 32),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('FINAL RATING', style: labelStyle),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (var value = 1; value <= 5; value++)
                          _RatingStar(
                            filled: value <= _rating,
                            onTap: () => setState(() => _rating = value),
                          ),
                      ],
                    ),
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
                          hintText: 'What did you think of the show?',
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
                            onPressed: reviewOnly && _rating == 0
                                ? null
                                : _save,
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
                                  ? 'Save Review'
                                  : show.isArchived
                                  ? 'Update Archive'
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
  const _RatingStar({required this.filled, required this.onTap});

  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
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
