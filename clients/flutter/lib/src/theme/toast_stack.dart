// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'mytv_theme.dart';

/// App-wide toasts, ported from the web `ToastContext` (see "Undo toasts" in
/// `docs/ui-patterns.md`).
///
/// - Toasts stack from the top of the screen, newest at the bottom of the
///   stack, like the web.
/// - Plain messages last [messageDuration]; undo toasts last [undoDuration].
/// - Tapping Undo on one toast restarts the full undo window on every other
///   undo toast, because someone walking back one click often has more to
///   walk back, and toasts should not vanish mid-scan.
/// - The X dismisses without undoing.
class ToastController extends ChangeNotifier {
  static const messageDuration = Duration(seconds: 3);
  static const undoDuration = Duration(seconds: 5);

  final List<ToastEntry> _toasts = <ToastEntry>[];
  final Map<int, Timer> _timers = <int, Timer>{};
  int _nextId = 0;

  List<ToastEntry> get toasts => List.unmodifiable(_toasts);

  void show(String message) {
    _add(ToastEntry(id: _nextId++, message: message), messageDuration);
  }

  void undo(String message, VoidCallback onUndo) {
    _add(
      ToastEntry(id: _nextId++, message: message, onUndo: onUndo),
      undoDuration,
    );
  }

  void dismiss(int id) {
    _timers.remove(id)?.cancel();
    final before = _toasts.length;
    _toasts.removeWhere((toast) => toast.id == id);
    if (_toasts.length != before) notifyListeners();
  }

  void handleUndo(int id) {
    final toast = _toasts.where((toast) => toast.id == id).firstOrNull;
    if (toast?.onUndo == null) return;
    toast!.onUndo!();
    dismiss(id);
    for (final remaining in _toasts) {
      if (remaining.onUndo != null) {
        _schedule(remaining.id, undoDuration);
      }
    }
  }

  void _add(ToastEntry toast, Duration duration) {
    _toasts.add(toast);
    _schedule(toast.id, duration);
    notifyListeners();
  }

  void _schedule(int id, Duration duration) {
    _timers.remove(id)?.cancel();
    _timers[id] = Timer(duration, () => dismiss(id));
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}

class ToastEntry {
  const ToastEntry({required this.id, required this.message, this.onUndo});

  final int id;
  final String message;
  final VoidCallback? onUndo;
}

/// Puts [controller]'s toasts above [child], the app's navigator, so they
/// show over every page and dialog. It has its own [Overlay] because the
/// toasts' buttons have tooltips and the navigator's overlay is below.
class ToastLayer extends StatefulWidget {
  const ToastLayer({super.key, required this.controller, required this.child});

  final ToastController controller;
  final Widget child;

  @override
  State<ToastLayer> createState() => _ToastLayerState();
}

class _ToastLayerState extends State<ToastLayer> {
  late final OverlayEntry _app = OverlayEntry(builder: (_) => widget.child);

  // A Stack with only the positioned toasts lets taps through elsewhere.
  late final OverlayEntry _toasts = OverlayEntry(
    builder: (_) =>
        Stack(children: [ToastStack(controller: widget.controller)]),
  );

  @override
  void didUpdateWidget(ToastLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _app.markNeedsBuild();
    _toasts.markNeedsBuild();
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(initialEntries: [_app, _toasts]);
  }
}

/// Renders [controller]'s toasts pinned to the top centre. Must be placed in
/// a [Stack] that covers the screen.
class ToastStack extends StatelessWidget {
  const ToastStack({super.key, required this.controller});

  final ToastController controller;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final toasts = controller.toasts;
            if (toasts.isEmpty) return const SizedBox.shrink();
            return Align(
              alignment: Alignment.topCenter,
              child: FractionallySizedBox(
                widthFactor: 0.9,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 384),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final toast in toasts)
                          _ToastCard(
                            key: ValueKey(toast.id),
                            toast: toast,
                            controller: controller,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ToastCard extends StatelessWidget {
  const _ToastCard({super.key, required this.toast, required this.controller});

  final ToastEntry toast;
  final ToastController controller;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final foreground = palette.onAccent;
    // Slides down into place on first build, like the web's motion entry.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, -50 * (1 - t)),
          child: child,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: palette.accent,
          elevation: 8,
          shadowColor: Colors.black45,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: foreground.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      Icons.info_outline,
                      size: 16,
                      color: foreground,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      toast.message,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                      ),
                    ),
                  ),
                ),
                if (toast.onUndo != null) ...[
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () => controller.handleUndo(toast.id),
                    style: TextButton.styleFrom(
                      foregroundColor: foreground,
                      backgroundColor: foreground.withValues(alpha: 0.15),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    icon: const Icon(Icons.undo, size: 12),
                    // Styled on the label, not the button, so it keeps the
                    // theme font.
                    label: const Text(
                      'UNDO',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ],
                IconButton(
                  tooltip: 'Dismiss',
                  onPressed: () => controller.dismiss(toast.id),
                  icon: const Icon(Icons.close, size: 16),
                  color: foreground.withValues(alpha: 0.7),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
