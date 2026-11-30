// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../shows/page_filter.dart';
import '../shows/show_rating.dart';
import '../shows/title_identity.dart';
import '../theme/dashed_border.dart';
import '../theme/mytv_theme.dart';
import '../theme/segmented_toggle.dart';
import 'page_header.dart';

// The page filter's header button, its sheet, and the empty state a page
// shows while the filter hides everything, ported from the web's
// `PageFilter.tsx` (_Page filter_ in docs/architecture.md). There is no room for
// active-filter chips under the header, so the button's tint and dot and
// the empty state are what say it is on.

/// The header button: grey while off, accent-tinted with a dot while on.
class PageFilterButton extends StatelessWidget {
  const PageFilterButton({
    super.key,
    required this.isOn,
    required this.onPressed,
  });

  final bool isOn;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        PageIconButton(
          icon: Icons.filter_list,
          tooltip: isOn ? 'Filter, on' : 'Filter',
          onPressed: onPressed,
          background: isOn ? palette.accentTint : palette.surfaceMuted,
          foreground: isOn ? palette.onAccentTint : palette.textMedium,
        ),
        if (isOn)
          Positioned(
            top: -4,
            right: -4,
            child: IgnorePointer(
              child: Container(
                key: const ValueKey('page-filter-dot'),
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: palette.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.page, width: 2),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Opens the filter sheet for [page]. Each choice applies as it is tapped,
/// through [onChanged]; the sheet keeps its own copy, so it stays current
/// while open over the page.
Future<void> showPageFilterSheet({
  required BuildContext context,
  required FilterPage page,
  required PageFilter filter,
  required List<LocalRecommender> recommenders,
  required ValueChanged<PageFilter> onChanged,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _PageFilterSheet(
      page: page,
      filter: filter,
      recommenders: recommenders,
      onChanged: onChanged,
    ),
  );
}

class _PageFilterSheet extends StatefulWidget {
  const _PageFilterSheet({
    required this.page,
    required this.filter,
    required this.recommenders,
    required this.onChanged,
  });

  final FilterPage page;
  final PageFilter filter;
  final List<LocalRecommender> recommenders;
  final ValueChanged<PageFilter> onChanged;

  @override
  State<_PageFilterSheet> createState() => _PageFilterSheetState();
}

class _PageFilterSheetState extends State<_PageFilterSheet> {
  late PageFilter _filter = widget.filter;
  late final List<RecommenderChoice> _people = recommenderChoices(
    widget.recommenders,
  );

  static final _ratingLabels = {
    RatingChoice.liked: ratingLabel(3)!,
    RatingChoice.ok: ratingLabel(2)!,
    RatingChoice.notForMe: ratingLabel(1)!,
    RatingChoice.unrated: 'Unrated',
  };

  void _update(PageFilter filter) {
    setState(() => _filter = filter);
    widget.onChanged(filter);
  }

  static Set<T> _toggled<T>(Set<T> set, T value) =>
      set.contains(value) ? ({...set}..remove(value)) : {...set, value};

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // Tailwind `sm` breakpoint: below it the web shows a bottom sheet.
    final isPhone = size.width < 640;
    final palette = MyTvPalette.of(context);
    final groups = pageFilterGroups(widget.page);
    final isOn = effectivePageFilter(
      _filter,
      widget.page,
      widget.recommenders,
    ).isOn;

    return Dialog(
      alignment: isPhone ? Alignment.bottomCenter : Alignment.center,
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 24,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 512,
          maxHeight: size.height * .85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 12, 16),
              child: _buildHeader(palette),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 24,
                  children: [
                    if (groups.mediaType) _buildMediaType(),
                    _buildPeople(palette),
                    if (groups.rating) _buildRatings(),
                    if (groups.suggestToOthers) _buildSuggestToOthers(palette),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: _FooterButton(
                      label: 'Clear',
                      onPressed: isOn
                          ? () => _update(_filter.clearedOn(widget.page))
                          : null,
                      background: palette.surfaceMuted,
                      foreground: palette.textStrong,
                    ),
                  ),
                  Expanded(
                    child: _FooterButton(
                      label: 'Done',
                      onPressed: () => Navigator.of(context).pop(),
                      background: palette.inverse,
                      foreground: palette.onInverse,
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

  Widget _buildHeader(MyTvPalette palette) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'FILTER',
                style: TextStyle(
                  fontSize: 20,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                  color: palette.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'SHOW ONLY WHAT MATCHES',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.25,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.close, size: 20, color: palette.textTertiary),
        ),
      ],
    );
  }

  Widget _buildPeople(MyTvPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _GroupLabel('RECOMMENDED BY'),
        if (_people.isEmpty)
          Text(
            'No one has recommended anything yet.',
            style: TextStyle(fontSize: 12, color: palette.textSecondary),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final person in _people)
                _FilterPill(
                  label: person.name,
                  icon: person.isFriend ? Icons.person_outline : null,
                  dashed: !person.isFriend,
                  tooltip: person.isFriend ? null : 'Not in your friends',
                  selected: _filter.recommendedBy.contains(person.key),
                  onTap: () => _update(
                    _filter.copyWith(
                      recommendedBy: _toggled(
                        _filter.recommendedBy,
                        person.key,
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  // One choice, unlike the other groups: picking TV and Movies would mean
  // both, which is no filter.
  Widget _buildMediaType() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _GroupLabel('TYPE'),
        SegmentedToggle<MediaType?>(
          value: _filter.mediaType,
          options: const [
            (null, 'Both'),
            (MediaType.tv, 'TV'),
            (MediaType.movie, 'Movies'),
          ],
          onChanged: (value) => _update(_filter.withMediaType(value)),
        ),
      ],
    );
  }

  Widget _buildRatings() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _GroupLabel('RATING'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final choice in ratingChoices)
              _FilterPill(
                label: _ratingLabels[choice]!,
                selected: _filter.ratings.contains(choice),
                onTap: () => _update(
                  _filter.copyWith(ratings: _toggled(_filter.ratings, choice)),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // The whole row toggles, not just the switch, as in App Settings, because
  // the switch alone is a small target on a phone.
  Widget _buildSuggestToOthers(MyTvPalette palette) {
    void toggle() =>
        _update(_filter.copyWith(suggestToOthers: !_filter.suggestToOthers));
    return MergeSemantics(
      child: InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Suggest to others',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ),
            // Colored by the theme's switch theme.
            Switch(value: _filter.suggestToOthers, onChanged: (_) => toggle()),
          ],
        ),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 1,
          color: MyTvPalette.of(context).textTertiary,
        ),
      ),
    );
  }
}

/// The web's filter pill: solid accent with a check when picked; a name kept
/// as text, not a friend, has a dashed edge while not picked.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.dashed = false,
    this.tooltip,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool dashed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final foreground = selected ? palette.onAccent : palette.textStrong;
    final leadingIcon = selected ? Icons.check : icon;
    Widget pill = Material(
      color: selected ? palette.accent : palette.surfaceMuted,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (leadingIcon != null)
                Icon(leadingIcon, size: 12, color: foreground),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (dashed && !selected) {
      pill = CustomPaint(
        foregroundPainter: DashedBorderPainter(
          color: palette.textFaint,
          radius: 16,
          strokeWidth: 1,
        ),
        child: pill,
      );
    }
    if (tooltip != null) pill = Tooltip(message: tooltip, child: pill);
    return Semantics(selected: selected, button: true, child: pill);
  }
}

class _FooterButton extends StatelessWidget {
  const _FooterButton({
    required this.label,
    required this.onPressed,
    required this.background,
    required this.foreground,
  });

  final String label;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// In place of a page's empty copy while the filter hides everything.
class FilterEmptyState extends StatelessWidget {
  const FilterEmptyState({super.key, required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: palette.surfaceInset,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: palette.border),
            ),
            child: Icon(Icons.filter_list, size: 32, color: palette.textFaint),
          ),
          const SizedBox(height: 16),
          Text(
            'Nothing matches your filter.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              fontStyle: FontStyle.italic,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 16),
          Material(
            color: palette.accent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: onClear,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  'Clear Filter',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.onAccent,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
