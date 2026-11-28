// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import '../theme/mytv_theme.dart';
import 'just_watch_credit.dart';

/// The streaming-service field of the show dialogs, ported from the web's
/// `ServicePicker`.
///
/// - [suggestions] come from `SourceHelper.suggestServices`: the profile's
///   sources the show is on, or TMDB's top pick when none match.
/// - The field shows the chosen service. With none chosen it shows the one
///   suggestion, if there is exactly one, as a hint without choosing it, so
///   a save never sets a service the user did not pick.
/// - Opening it lists the matching sources under Available On, then the
///   other sources; with no match, TMDB's pick comes first. "Add or Search
///   More" switches to the popular services that are not sources yet, and a
///   custom name.
/// - When the chosen service is not the one suggestion, Override switches
///   to it.
///
/// The web's list floats over the dialog. This one opens in place below the
/// field, because the field sits near the foot of a scrolling dialog and a
/// floating list would run off a phone screen.
class ServicePicker extends StatefulWidget {
  const ServicePicker({
    super.key,
    required this.value,
    required this.onChanged,
    required this.sources,
    this.suggestions = ServiceSuggestions.none,
    this.label = 'Streaming Service',
  });

  final String value;
  final ValueChanged<String> onChanged;
  final List<LocalSource> sources;
  final ServiceSuggestions suggestions;
  final String label;

  @override
  State<ServicePicker> createState() => _ServicePickerState();
}

class _ServicePickerState extends State<ServicePicker> {
  final _customController = TextEditingController();
  final _panelKey = GlobalKey();
  var _open = false;
  var _addView = false;

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _setOpen(bool open) {
    setState(() {
      _open = open;
      _addView = false;
    });
    if (open) {
      // The field is near the foot of its dialog, so bring the list into view.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final panel = _panelKey.currentContext;
        if (panel != null && panel.mounted) {
          Scrollable.ensureVisible(
            panel,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            duration: const Duration(milliseconds: 200),
          );
        }
      });
    }
  }

  void _select(String name) {
    widget.onChanged(name);
    _customController.clear();
    _setOpen(false);
  }

  void _addCustom() {
    final name = _customController.text.trim();
    if (name.isNotEmpty) _select(name);
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      onTapOutside: _open ? (_) => _setOpen(false) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              widget.label.toUpperCase(),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: MyTvPalette.of(context).textTertiary,
              ),
            ),
          ),
          _buildField(),
          if (_open) ...[const SizedBox(height: 8), _buildPanel()],
        ],
      ),
    );
  }

  LocalSource? _sourceNamed(String name) {
    final key = name.trim().toLowerCase();
    if (key.isEmpty) return null;
    for (final source in widget.sources) {
      if (source.name.toLowerCase() == key) return source;
    }
    return null;
  }

  /// The one service the field can offer: a single matching source, or
  /// TMDB's pick when no source matches.
  String? get _offered => widget.suggestions.single ?? widget.suggestions.hint;

  /// Two names are one service when they match, or resolve to the same
  /// source through aliases.
  bool _isSameService(String a, String b) {
    if (a.toLowerCase() == b.toLowerCase()) return true;
    final sourceA = _sourceNamed(a);
    final sourceB = _sourceNamed(b);
    return sourceA != null &&
        sourceB != null &&
        SourceHelper.aliasRootSource(sourceA, widget.sources).id ==
            SourceHelper.aliasRootSource(sourceB, widget.sources).id;
  }

  Widget _buildField() {
    final value = widget.value;
    final suggestion = _offered;
    final selectedSource = _sourceNamed(value);
    final isOta = selectedSource?.type == 'ota';
    final palette = MyTvPalette.of(context);
    final (iconBg, iconColor) = selectedSource == null
        ? (palette.surfaceStrong, palette.textSecondary)
        : isOta
        ? (palette.warning.border!, palette.warning.foreground)
        : (palette.accentBorder, palette.accent);
    final showOverride =
        value.isNotEmpty &&
        suggestion != null &&
        !_isSameService(value, suggestion);

    return Material(
      color: palette.surfaceInset,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _open ? palette.focus : palette.border,
          width: 2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _setOpen(!_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  isOta ? Icons.tv : Icons.movie_outlined,
                  size: 14,
                  color: iconColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: _buildFieldText(value, suggestion)),
              if (showOverride) ...[
                const SizedBox(width: 8),
                _OverrideChip(
                  suggestion: suggestion,
                  onTap: () => _select(suggestion),
                ),
              ],
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  Icons.keyboard_arrow_down,
                  size: 18,
                  color: palette.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFieldText(String value, String? suggestion) {
    final style = TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: 16,
      color: MyTvPalette.of(context).text,
    );
    final text = value.isNotEmpty
        ? value
        : suggestion != null
        ? 'Suggested: $suggestion'
        : 'Select a service...';
    return Text(text, style: style, overflow: TextOverflow.ellipsis);
  }

  Widget _buildPanel() {
    final palette = MyTvPalette.of(context);
    return Container(
      key: _panelKey,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        // A light shadow: the list opens in place, so the web's floating
        // `shadow-2xl` would show as a grey band below it.
        boxShadow: palette.shadowSm,
      ),
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 250),
          child: _addView
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                        child: _buildAddChoices(),
                      ),
                    ),
                    // Kept in view below the scrolling list, as the web's
                    // sticky footer.
                    _buildCustomEntry(),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(8),
                        child: _buildListView(),
                      ),
                    ),
                    if (widget.suggestions.matches.isNotEmpty ||
                        widget.suggestions.hint != null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            top: BorderSide(color: palette.border),
                          ),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: JustWatchCredit(),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildListView() {
    final hint = widget.suggestions.hint;
    final matchedSources = [
      for (final name in widget.suggestions.matches) ?_sourceNamed(name),
    ];
    final matchedNames = {
      for (final name in widget.suggestions.matches) name.toLowerCase(),
    };
    final otherSources =
        widget.sources
            .where(
              (source) => !matchedNames.contains(source.name.toLowerCase()),
            )
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    final palette = MyTvPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hint != null && _sourceNamed(hint) == null)
          _PanelRow(
            icon: Icons.auto_fix_high,
            iconBg: palette.accentBorder,
            iconColor: palette.accent,
            caption: 'AI Suggestion',
            name: hint,
            selected: widget.value == hint,
            onTap: () => _select(hint),
          ),
        if (matchedSources.isNotEmpty) ...[
          const _PanelHeading('Available On'),
          for (final source in matchedSources) _sourceRow(source),
        ],
        if (otherSources.isNotEmpty) ...[
          const _PanelHeading('My Sources'),
          for (final source in otherSources) _sourceRow(source),
        ],
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _addView = true),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.add, size: 16, color: palette.accent),
                const SizedBox(width: 8),
                Text(
                  'ADD OR SEARCH MORE',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: palette.accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sourceRow(LocalSource source) {
    final isOta = source.type == 'ota';
    final palette = MyTvPalette.of(context);
    return _PanelRow(
      icon: isOta ? Icons.tv : Icons.movie_outlined,
      iconBg: isOta ? palette.warning.background : palette.accentTint,
      iconColor: isOta ? palette.warning.foreground : palette.onAccentTint,
      name: source.name,
      selected: widget.value == source.name,
      highlightSelected: true,
      onTap: () => _select(source.name),
    );
  }

  Widget _buildAddChoices() {
    final popular = [
      for (final service in SourceHelper.majorServices)
        if (_sourceNamed(service.name) == null) service.name,
    ];
    final palette = MyTvPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _addView = false),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.chevron_left,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'BACK TO SOURCES',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: palette.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (popular.isNotEmpty) ...[
          const _PanelHeading('Popular Services'),
          Padding(
            padding: const EdgeInsets.all(4),
            child: GridView(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                mainAxisExtent: 44,
              ),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final name in popular)
                  _PopularTile(
                    name: name,
                    selected: widget.value == name,
                    onTap: () => _select(name),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCustomEntry() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const _PanelHeading('Custom Service'),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _customController,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _addCustom(),
                  style: TextStyle(
                    fontSize: 14,
                    color: MyTvPalette.of(context).text,
                  ),
                  decoration: myTvInputDecoration(
                    context,
                    hint: 'e.g. Plex, Criterion...',
                    inset: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _AddButton(
                onPressed: _customController.text.trim().isEmpty
                    ? null
                    : _addCustom,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PanelHeading extends StatelessWidget {
  const _PanelHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.4,
          color: MyTvPalette.of(context).textTertiary,
        ),
      ),
    );
  }
}

class _PanelRow extends StatelessWidget {
  const _PanelRow({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.name,
    required this.selected,
    required this.onTap,
    this.caption,
    this.highlightSelected = false,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String name;
  final String? caption;
  final bool selected;

  /// Source rows get a grey background when chosen; the suggestion row only
  /// a check, as on the web.
  final bool highlightSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final nameStyle = TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: 16,
      color: palette.text,
    );
    return Material(
      color: selected && highlightSelected
          ? palette.surfaceMuted
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: caption == null
                    ? Text(name, style: nameStyle)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            caption!.toUpperCase(),
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.4,
                              color: palette.accent,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(name, style: nameStyle),
                        ],
                      ),
              ),
              if (selected) Icon(Icons.check, size: 16, color: palette.accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _PopularTile extends StatelessWidget {
  const _PopularTile({
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Material(
      color: selected ? palette.accentTint : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? palette.accentFaint : Colors.transparent,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: selected ? palette.onAccentTint : palette.textMedium,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverrideChip extends StatelessWidget {
  const _OverrideChip({required this.suggestion, required this.onTap});

  final String suggestion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tint = MyTvPalette.of(context).caution;
    return Tooltip(
      message: 'Use TMDB suggestion: $suggestion',
      child: Material(
        color: tint.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: BorderSide(color: tint.border!),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              'Override',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: tint.foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: Material(
        color: palette.accent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Text(
              'ADD',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
                color: palette.onAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
