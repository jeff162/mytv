// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

/// Wraps a page's first sliver and scrolls the page to the top when
/// [listKey] changes, as the web `useScrollToTop` does. The scroll view would
/// otherwise keep its position, which means nothing in the new list and can
/// leave its start under a pinned header.
class ScrollToTop extends StatefulWidget {
  const ScrollToTop({super.key, required this.listKey, required this.sliver});

  /// What the user has chosen to list. Not a held layout's view key: a pull
  /// to refresh starts a second visit when its sync ends, by which time the
  /// user may have scrolled.
  final String listKey;
  final Widget sliver;

  @override
  State<ScrollToTop> createState() => _ScrollToTopState();
}

class _ScrollToTopState extends State<ScrollToTop> {
  @override
  void didUpdateWidget(ScrollToTop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listKey == widget.listKey) return;
    // After the frame, because scrolling notifies widgets above this one
    // (scrollbar, refresh indicator), which cannot change while it builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.of(context).position.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) => widget.sliver;
}
