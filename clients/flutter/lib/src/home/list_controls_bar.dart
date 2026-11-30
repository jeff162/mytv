// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../shows/list_controls.dart';
import '../theme/mytv_theme.dart';

/// What a page lists and in what order, and how to change it.
class ListControls {
  const ListControls({
    required this.search,
    required this.onSearch,
    required this.sort,
    required this.onSort,
  });

  final String search;
  final ValueChanged<String> onSearch;
  final ListSort sort;
  final ValueChanged<ListSort> onSort;

  bool get searching => search.trim().isNotEmpty;

  /// Choosing what to list starts a new visit for the held layout.
  String get viewKey => '${sort.name}|${search.trim()}';
}

/// The search box and sort under a page's header, the web `ListControls`.
class ListControlsBar extends StatefulWidget {
  const ListControlsBar({super.key, required this.controls, this.sortList});

  final ListControls controls;

  /// Left out where the list has one order.
  final SortList? sortList;

  @override
  State<ListControlsBar> createState() => _ListControlsBarState();
}

class _ListControlsBarState extends State<ListControlsBar> {
  late final _text = TextEditingController(text: widget.controls.search);

  @override
  void didUpdateWidget(ListControlsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Cleared from outside, as on a profile switch.
    if (widget.controls.search != _text.text) {
      _text.text = widget.controls.search;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final controls = widget.controls;
    final list = widget.sortList;
    return Row(
      spacing: 8,
      children: [
        Expanded(
          child: TextField(
            controller: _text,
            onChanged: controls.onSearch,
            textInputAction: TextInputAction.search,
            autocorrect: false,
            style: const TextStyle(fontSize: 14),
            decoration:
                myTvInputDecoration(
                  context,
                  hint: 'Search',
                  inset: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                ).copyWith(
                  prefixIcon: Icon(
                    Icons.search,
                    size: 16,
                    color: palette.textTertiary,
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 34),
                  suffixIcon: controls.search.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () => controls.onSearch(''),
                          icon: const Icon(Icons.close, size: 16),
                          color: palette.textTertiary,
                          padding: EdgeInsets.zero,
                        ),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 34,
                    maxHeight: 34,
                  ),
                ),
          ),
        ),
        if (list != null)
          PopupMenuButton<ListSort>(
            tooltip: 'Sort by',
            initialValue: controls.sort,
            onSelected: controls.onSort,
            color: palette.surface,
            itemBuilder: (_) => [
              for (final choice in list.choices)
                PopupMenuItem(
                  value: choice,
                  child: Text(
                    choice.label(list),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: choice == controls.sort
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: palette.text,
                    ),
                  ),
                ),
            ],
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: palette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Icon(
                      Icons.swap_vert,
                      size: 16,
                      color: palette.textTertiary,
                    ),
                    Text(
                      controls.sort.label(list),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: palette.textMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// What a search with no match shows, the web `SearchEmptyState`.
class SearchEmptyState extends StatelessWidget {
  const SearchEmptyState({super.key, this.onClearFilter});

  /// Given while the page filter is on, as it may be what hides the match.
  final VoidCallback? onClearFilter;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
      child: Column(
        spacing: 16,
        children: [
          Text(
            onClearFilter == null
                ? 'No titles match your search.'
                : 'No titles match your search and filter.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontStyle: FontStyle.italic,
              color: palette.textTertiary,
            ),
          ),
          if (onClearFilter != null)
            FilledButton(
              onPressed: onClearFilter,
              child: const Text('Clear Filter'),
            ),
        ],
      ),
    );
  }
}
