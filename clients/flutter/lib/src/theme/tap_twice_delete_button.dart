// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';

/// The web's small trash button for deleting in place (see "Two-tap confirm
/// for destructive actions" in `docs/ui-patterns.md`): the first tap turns it
/// red with "Confirm", and a second tap within three seconds deletes. Used on
/// recommendation cards and Friend Network rows; the Library card's full
/// height delete rail is a different shape.
class TapTwiceDeleteButton extends StatefulWidget {
  const TapTwiceDeleteButton({
    super.key,
    required this.tooltip,
    required this.onDelete,
    this.padding = 6,
  });

  final String tooltip;
  final VoidCallback onDelete;

  /// The idle padding: 6 for the web's `p-1.5`, 8 for `p-2`.
  final double padding;

  @override
  State<TapTwiceDeleteButton> createState() => _TapTwiceDeleteButtonState();
}

class _TapTwiceDeleteButtonState extends State<TapTwiceDeleteButton> {
  static const _confirmWindow = Duration(seconds: 3);

  bool _confirming = false;
  Timer? _confirmTimer;

  @override
  void dispose() {
    _confirmTimer?.cancel();
    super.dispose();
  }

  void _onTap() {
    _confirmTimer?.cancel();
    if (_confirming) {
      setState(() => _confirming = false);
      widget.onDelete();
      return;
    }
    setState(() => _confirming = true);
    _confirmTimer = Timer(_confirmWindow, () {
      if (mounted) setState(() => _confirming = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final confirming = _confirming;
    final palette = MyTvPalette.of(context);
    return Tooltip(
      message: confirming ? 'Tap again to delete' : widget.tooltip,
      child: Material(
        color: confirming ? palette.danger : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: _onTap,
          borderRadius: BorderRadius.circular(8),
          hoverColor: confirming ? null : palette.dangerTint,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            constraints: BoxConstraints(minWidth: confirming ? 60 : 0),
            padding: confirming
                ? const EdgeInsets.symmetric(vertical: 4)
                : EdgeInsets.all(widget.padding),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.delete_outline,
                  size: confirming ? 16 : 14,
                  color: confirming ? palette.onDanger : palette.textFaint,
                ),
                if (confirming)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'CONFIRM',
                      style: TextStyle(
                        fontSize: 7,
                        fontWeight: FontWeight.w900,
                        color: palette.onDanger,
                      ),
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
