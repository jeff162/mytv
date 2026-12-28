// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';
import 'web_widgets.dart';

/// The shell of a panel that opens over a page, as the web's `Dialog` with an
/// `onClose` (ui-patterns.md → Modals & Overlays): a top bar that stays put,
/// with X at the left, the title, and the panel's [actions] at the right,
/// over a body that scrolls and an optional pinned [footer].
///
/// - With [unsaved], a tap outside does nothing, and X and the system's back
///   gesture ask before discarding. Saving pops the route itself, which does
///   not ask.
/// - The panel handles taps outside it, because the route's own barrier can't
///   be told apart from the back gesture. Open one that can have unsaved
///   changes with `barrierDismissible: false`, so that no edge of the barrier
///   is left to answer.
class PanelDialog extends StatelessWidget {
  const PanelDialog({
    super.key,
    this.title,
    this.subtitle,
    this.leading,
    this.actions = const [],
    this.unsaved = false,
    this.busy = false,
    this.closesOnOutsideTap = true,
    this.maxWidth = 384,
    this.placement = PanelPlacement.low,
    this.padding = const EdgeInsets.all(24),
    this.scrolls = true,
    this.footer,
    required this.child,
  });

  final String? title;
  final String? subtitle;

  /// Beside the X, such as Share's Back.
  final Widget? leading;
  final List<Widget> actions;
  final bool unsaved;

  /// While saving, nothing closes the panel.
  final bool busy;
  final bool closesOnOutsideTap;
  final double maxWidth;
  final PanelPlacement placement;
  final EdgeInsets padding;

  /// Off for a body that keeps its own scrolling part, and so needs its
  /// height bounded instead.
  final bool scrolls;
  final Widget? footer;
  final Widget child;

  /// Below this height, such as a phone on its side with the keyboard up, a
  /// pinned footer would leave the body no room, so it scrolls too.
  static const _pinnedFooterMinHeight = 320.0;

  Future<void> _close(BuildContext context) async {
    if (busy) return;
    if (unsaved && !await confirmDiscardChanges(context)) return;
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final size = MediaQuery.sizeOf(context);
    // Tailwind `sm` breakpoint.
    final isPhone = size.width < 640;
    final footer = this.footer;
    return PopScope(
      canPop: !unsaved && !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close(context));
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: closesOnOutsideTap && !unsaved && !busy
                  ? () => Navigator.of(context).pop()
                  : null,
            ),
          ),
          Dialog(
            alignment: isPhone && placement != PanelPlacement.center
                ? Alignment.bottomCenter
                : Alignment.center,
            insetPadding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              isPhone && placement == PanelPlacement.aboveNavigation ? 96 : 16,
            ),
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
                maxWidth: maxWidth,
                maxHeight: size.height * .85,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final pinsFooter =
                      !scrolls ||
                      constraints.maxHeight >= _pinnedFooterMinHeight;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildBar(context, palette),
                      Flexible(
                        child: scrolls
                            ? SingleChildScrollView(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(padding: padding, child: child),
                                    if (footer != null && !pinsFooter) footer,
                                  ],
                                ),
                              )
                            : Padding(padding: padding, child: child),
                      ),
                      if (footer != null && pinsFooter) footer,
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBar(BuildContext context, MyTvPalette palette) {
    final title = this.title;
    final subtitle = this.subtitle;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: title == null
            ? null
            : Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          spacing: 4,
          children: [
            IconButton(
              tooltip: 'Close',
              onPressed: busy ? null : () => unawaited(_close(context)),
              icon: const Icon(Icons.close, size: 20),
              color: palette.textSecondary,
            ),
            ?leading,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null)
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: palette.text,
                      ),
                    ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// Where a [PanelDialog] sits on a phone. A wider screen centers it.
enum PanelPlacement {
  low,

  /// Low, but clear of the navigation bar.
  aboveNavigation,
  center,
}

/// Save in a [PanelDialog]'s top bar: grey until there is something to save.
class PanelSaveButton extends StatelessWidget {
  const PanelSaveButton({
    super.key,
    required this.onPressed,
    this.busy = false,
  });

  /// Null while there is nothing to save.
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return IconButton(
      tooltip: 'Save',
      onPressed: busy ? null : onPressed,
      style: IconButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        disabledBackgroundColor: Colors.transparent,
        disabledForegroundColor: palette.textFaint,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: busy
          ? SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: palette.accent,
              ),
            )
          : const Icon(Icons.save_outlined, size: 20),
    );
  }
}

/// Asks before losing what was changed. True to discard it.
Future<bool> confirmDiscardChanges(BuildContext context) async {
  final discard = await showDialog<bool>(
    context: context,
    builder: (context) => WebDialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Discard changes?',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: MyTvPalette.of(context).text,
            ),
          ),
          const SizedBox(height: 24),
          DialogButton(
            label: 'Keep editing',
            primary: true,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          const SizedBox(height: 8),
          DialogButton(
            label: 'Discard',
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    ),
  );
  return discard ?? false;
}
