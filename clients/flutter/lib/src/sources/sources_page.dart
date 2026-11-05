// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/material.dart';

import '../local/local_models.dart';
import '../shows/library_ordering.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';
import 'source_edit_sheet.dart';
import 'source_form_widgets.dart';
import 'source_helper.dart';

/// The web's Sources page, opened from Library's Manage Sources button and
/// from Settings: one tile per source plus the major services not added
/// yet. Tapping a tile adds it, turns it back on, or (tapped twice)
/// suspends it; the pencil opens the Edit sheet and the trash (tapped twice)
/// deletes it. Add Custom Source opens a form in the page.
class SourcesPage extends StatefulWidget {
  const SourcesPage({
    super.key,
    required this.sources,
    required this.onAddService,
    required this.onActivate,
    required this.onSuspend,
    required this.onDelete,
    required this.onSaveEdit,
    required this.onAddCustom,
    required this.onNotice,
  });

  final List<LocalSource> sources;

  /// Adds a major service from its tile.
  final void Function(String name, String type) onAddService;

  /// Turns a source on. The page has already followed aliases and a
  /// suspended provider to the source that needs it.
  final ValueChanged<LocalSource> onActivate;

  /// Suspends a source, after the second tap. Aliases are already followed.
  final ValueChanged<LocalSource> onSuspend;
  final ValueChanged<LocalSource> onDelete;

  /// Saves the Edit sheet; resolves to whether it saved.
  final Future<bool> Function(LocalSource source, SourceEdit edit) onSaveEdit;

  /// Adds a source from the Add Custom Source form, after the page has
  /// refused a name already listed.
  final void Function(String name, String type, String? networkName)
  onAddCustom;

  /// Shows a message, such as why a name was refused.
  final ValueChanged<String> onNotice;

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

enum _SortMode { inUse, alpha }

class _Item {
  const _Item({required this.name, required this.type, this.source});

  final String name;
  final String type;

  /// Null for a major service not added yet.
  final LocalSource? source;
}

class _SourcesPageState extends State<SourcesPage> {
  /// How long a first tap waits for the second, as on the web.
  static const _confirmWindow = Duration(seconds: 3);

  _SortMode _sortMode = _SortMode.inUse;
  bool _adding = false;
  String? _confirmingSuspendId;
  String? _confirmingDeleteId;
  Timer? _confirmTimer;

  @override
  void dispose() {
    _confirmTimer?.cancel();
    super.dispose();
  }

  /// Arms one tap-twice confirmation, which cancels the other kind.
  void _armConfirm({String? suspendId, String? deleteId}) {
    _confirmTimer?.cancel();
    setState(() {
      _confirmingSuspendId = suspendId;
      _confirmingDeleteId = deleteId;
    });
    _confirmTimer = Timer(_confirmWindow, () {
      if (!mounted) return;
      setState(() {
        _confirmingSuspendId = null;
        _confirmingDeleteId = null;
      });
    });
  }

  void _clearConfirm() => _armConfirm();

  List<_Item> _items() {
    final byKey = <String, _Item>{
      for (final source in widget.sources)
        source.name.toLowerCase(): _Item(
          name: source.name,
          type: source.type,
          source: source,
        ),
    };
    for (final service in SourceHelper.majorServices) {
      byKey.putIfAbsent(
        service.name.toLowerCase(),
        () => _Item(name: service.name, type: service.type),
      );
    }
    return byKey.values.toList()
      ..sort((a, b) => LibraryOrdering.compareNames(a.name, b.name));
  }

  LocalSource _aliasRoot(LocalSource source) =>
      SourceHelper.aliasRootSource(source, widget.sources);

  bool _isActive(LocalSource source) =>
      SourceHelper.effectiveActive(source, widget.sources);

  bool _isMapped(LocalSource source) =>
      SourceHelper.normalizeOptionalValue(source.aliasForSourceId) != null ||
      SourceHelper.normalizeOptionalValue(source.providedBySourceId) != null;

  /// An alias is turned on and off through the source it names.
  LocalSource _toggleTarget(LocalSource source) =>
      SourceHelper.normalizeOptionalValue(source.aliasForSourceId) != null
      ? _aliasRoot(source)
      : source;

  void _onTileTap(_Item item) {
    final source = item.source;
    if (source == null) {
      widget.onAddService(item.name, item.type);
      return;
    }

    if (!_isActive(source)) {
      var target = _toggleTarget(source);
      // A carried channel that is itself on is off because its provider
      // is, so turning it on means turning the provider on.
      final providerId = SourceHelper.normalizeOptionalValue(
        source.providedBySourceId,
      );
      if (providerId != null && source.isActive) {
        final provider = SourceHelper.sourceById(widget.sources, providerId);
        if (provider != null && !_isActive(provider)) {
          target = _toggleTarget(provider);
        }
      }
      _clearConfirm();
      widget.onActivate(target);
      return;
    }

    final suspendTarget = _toggleTarget(source);
    if (_confirmingSuspendId == suspendTarget.id) {
      _clearConfirm();
      widget.onSuspend(suspendTarget);
    } else {
      _armConfirm(suspendId: suspendTarget.id);
    }
  }

  void _onTrashTap(LocalSource source) {
    if (_confirmingDeleteId == source.id) {
      _clearConfirm();
      widget.onDelete(source);
    } else {
      _armConfirm(deleteId: source.id);
    }
  }

  void _onEditTap(LocalSource source) {
    _clearConfirm();
    unawaited(
      showSourceEditSheet(
        context: context,
        source: source,
        sources: widget.sources,
        onSave: (edit) => widget.onSaveEdit(source, edit),
        onNotice: widget.onNotice,
      ),
    );
  }

  /// A name already listed is refused with a message and the form stays
  /// open, as on the web.
  void _addCustom(String name, String type, String networkName) {
    final key = name.toLowerCase();
    if (widget.sources.any((source) => source.name.toLowerCase() == key)) {
      widget.onNotice('"$name" is already in your sources list.');
      return;
    }
    setState(() => _adding = false);
    widget.onAddCustom(
      name,
      type,
      type == 'ota' ? SourceHelper.normalizeOptionalValue(networkName) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _items();

    return UtilityPage(
      title: 'Sources',
      subtitle: 'Tap to toggle • Edit to link • Trash to remove',
      trailing: _SortButton(
        mode: _sortMode,
        onTap: () => setState(() {
          _sortMode = _sortMode == _SortMode.inUse
              ? _SortMode.alpha
              : _SortMode.inUse;
        }),
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
      spacing: 12,
      children: [
        if (_sortMode == _SortMode.alpha)
          _TileGrid(tiles: [for (final item in items) _buildTile(item)])
        else
          ..._buildGroups(items),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _adding
              ? _AddSourceForm(
                  onCancel: () => setState(() => _adding = false),
                  onAdd: _addCustom,
                )
              : _AddCustomButton(onTap: () => setState(() => _adding = true)),
        ),
      ],
    );
  }

  /// Active and Suspended hold the primary sources (no alias or carrier);
  /// Mapped holds every aliased or carried source whatever its state,
  /// because that state comes from the source it points at.
  List<Widget> _buildGroups(List<_Item> items) {
    final groups = <String, List<_Item>>{
      'Active': [],
      'Mapped': [],
      'Suspended': [],
      'Available': [],
    };
    for (final item in items) {
      final source = item.source;
      final group = source == null
          ? 'Available'
          : _isMapped(source)
          ? 'Mapped'
          : _isActive(source)
          ? 'Active'
          : 'Suspended';
      groups[group]!.add(item);
    }
    return [
      for (final MapEntry(key: label, value: groupItems) in groups.entries)
        if (groupItems.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 8),
                child: Text.rich(
                  TextSpan(
                    text: label.toUpperCase(),
                    children: [
                      TextSpan(
                        text: '  ${groupItems.length}',
                        style: const TextStyle(
                          letterSpacing: 0,
                          color: MyTvColors.zinc300,
                        ),
                      ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 3,
                    color: MyTvColors.zinc400,
                  ),
                ),
              ),
              _TileGrid(
                tiles: [for (final item in groupItems) _buildTile(item)],
              ),
            ],
          ),
    ];
  }

  Widget _buildTile(_Item item) {
    final source = item.source;
    return _SourceTile(
      key: ValueKey(item.name.toLowerCase()),
      name: item.name,
      type: item.type,
      added: source != null,
      active: source != null && _isActive(source),
      relationshipLabel: source == null
          ? null
          : SourceHelper.relationshipLabel(source, widget.sources),
      confirmingSuspend:
          source != null && _confirmingSuspendId == _toggleTarget(source).id,
      confirmingDelete: source != null && _confirmingDeleteId == source.id,
      onTap: () => _onTileTap(item),
      onEdit: source == null ? null : () => _onEditTap(source),
      onDelete: source == null ? null : () => _onTrashTap(source),
    );
  }
}

/// The web's `grid grid-cols-2 gap-3`; tiles in a row share its height.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.tiles});

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    return Column(
      spacing: 12,
      children: [
        for (var i = 0; i < tiles.length; i += 2)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Expanded(child: tiles[i]),
                Expanded(
                  child: i + 1 < tiles.length
                      ? tiles[i + 1]
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    super.key,
    required this.name,
    required this.type,
    required this.added,
    required this.active,
    required this.relationshipLabel,
    required this.confirmingSuspend,
    required this.confirmingDelete,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final String name;
  final String type;
  final bool added;
  final bool active;
  final String? relationshipLabel;
  final bool confirmingSuspend;
  final bool confirmingDelete;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final suspended = added && !active;
    final borderColor = confirmingSuspend
        ? MyTvColors.amber400
        : active
        ? MyTvColors.emerald300
        : MyTvColors.zinc200;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: borderColor, width: confirmingSuspend ? 2 : 1),
    );
    final relationshipLabel = this.relationshipLabel;
    final onEdit = this.onEdit;
    final onDelete = this.onDelete;

    final tile = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: active ? myTvShadowSm : null,
      ),
      child: Material(
        color: suspended ? MyTvColors.zinc100 : Colors.white,
        shape: shape,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 108),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          type == 'ota' ? Icons.tv : Icons.movie_outlined,
                          size: 24,
                          color: active
                              ? MyTvColors.indigo600
                              : MyTvColors.zinc400,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          name,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.25,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? MyTvColors.zinc900
                                : MyTvColors.zinc600,
                          ),
                        ),
                        if (relationshipLabel != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            relationshipLabel,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 10,
                              height: 1.25,
                              color: MyTvColors.zinc500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (active)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: MyTvColors.emerald500,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                if (!added)
                  const Positioned(
                    top: 8,
                    left: 8,
                    child: Icon(Icons.add, size: 12, color: MyTvColors.zinc300),
                  ),
                if (onEdit != null)
                  Positioned(
                    top: 6,
                    right: 36,
                    child: _CornerButton(
                      icon: Icons.edit_outlined,
                      tooltip: 'Edit source',
                      onTap: onEdit,
                    ),
                  ),
                if (onDelete != null)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: _CornerButton(
                      icon: Icons.delete_outline,
                      tooltip: confirmingDelete
                          ? 'Tap again to delete'
                          : 'Remove source',
                      onTap: onDelete,
                      danger: confirmingDelete,
                    ),
                  ),
                if (confirmingSuspend)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 6,
                    child: Text(
                      'TAP AGAIN',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                        color: MyTvColors.amber600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      label: confirmingSuspend ? '$name, tap again to suspend' : null,
      child: suspended ? Opacity(opacity: 0.6, child: tile) : tile,
    );
  }
}

/// A tile's small pencil or trash button. The trash turns solid red while
/// it waits for the second tap.
class _CornerButton extends StatelessWidget {
  const _CornerButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: danger ? MyTvColors.red600 : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(
              icon,
              size: danger ? 14 : 12,
              color: danger ? Colors.white : MyTvColors.zinc300,
            ),
          ),
        ),
      ),
    );
  }
}

/// The header's In Use / A-Z switch.
class _SortButton extends StatelessWidget {
  const _SortButton({required this.mode, required this.onTap});

  final _SortMode mode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Toggle sort order',
      child: Material(
        color: MyTvColors.zinc100,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                const Icon(
                  Icons.swap_vert,
                  size: 12,
                  color: MyTvColors.zinc500,
                ),
                Text(
                  mode == _SortMode.inUse ? 'IN USE' : 'A-Z',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                    color: MyTvColors.zinc500,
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

/// The web's in-page Add Custom Source form. It focuses the name and
/// scrolls into view when it opens.
class _AddSourceForm extends StatefulWidget {
  const _AddSourceForm({required this.onCancel, required this.onAdd});

  final VoidCallback onCancel;

  /// The page closes the form if it accepts the source.
  final void Function(String name, String type, String networkName) onAdd;

  @override
  State<_AddSourceForm> createState() => _AddSourceFormState();
}

class _AddSourceFormState extends State<_AddSourceForm> {
  final _name = TextEditingController();
  final _network = TextEditingController();
  final _nameFocus = FocusNode();
  String _type = 'streaming';

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _nameFocus.requestFocus();
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 250),
          alignment: 0.1,
        ),
      );
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _network.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    widget.onAdd(name, _type, _network.text);
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = _name.text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MyTvColors.zinc200),
        // Tailwind `shadow-xl`.
        boxShadow: const [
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
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          SourceTypeToggle(
            value: _type,
            onChanged: (type) => setState(() => _type = type),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SourceFieldLabel('Service Name'),
              TextField(
                controller: _name,
                focusNode: _nameFocus,
                style: sourceFieldText,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: sourceFieldDecoration(
                  hint: 'e.g. Plex, Criterion...',
                ),
              ),
            ],
          ),
          if (_type == 'ota')
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SourceFieldLabel('Network (Optional)'),
                TextField(
                  controller: _network,
                  style: sourceFieldText,
                  decoration: sourceFieldDecoration(hint: 'e.g. CBS, ABC...'),
                ),
              ],
            ),
          const Text(
            'Add it first, then use Edit to mark it as the same service as another source or as a channel carried by one of your providers.',
            style: TextStyle(fontSize: 12, color: MyTvColors.zinc500),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: DialogButton(
                    label: 'Cancel',
                    onPressed: widget.onCancel,
                  ),
                ),
                Expanded(
                  child: DialogButton(
                    label: 'Add',
                    primary: true,
                    onPressed: canAdd ? _submit : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The web's dashed Add Custom Source button.
class _AddCustomButton extends StatelessWidget {
  const _AddCustomButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: const _DashedBorderPainter(),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                Icon(Icons.add, size: 18, color: MyTvColors.zinc500),
                Text(
                  'Add Custom Source',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: MyTvColors.zinc500,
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

/// Tailwind `border-2 border-dashed border-zinc-200 rounded-2xl`.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter();

  static const _dash = 6.0;
  static const _gap = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = MyTvColors.zinc200
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(16),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += _dash + _gap) {
        canvas.drawPath(metric.extractPath(start, start + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) => false;
}
