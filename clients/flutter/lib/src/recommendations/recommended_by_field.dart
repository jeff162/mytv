// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../theme/mytv_theme.dart';
import 'recommender_rows.dart';

/// What the "Recommended by" field needs from the screen around it.
class RecommendedByContext {
  const RecommendedByContext({
    required this.contacts,
    required this.recommenders,
    required this.titleOf,
    required this.addFriend,
    required this.linkRows,
  });

  final List<LocalContact> contacts;

  /// The profile's recommender rows, for the shows offered when a friend is
  /// added.
  final List<LocalRecommender> recommenders;

  /// The title of a row's show or recommendation, or null when it is gone.
  final String? Function(LocalRecommender row) titleOf;

  /// Adds a name-only friend, which needs no share code and works offline.
  final Future<LocalContact?> Function(String name) addFriend;

  /// Links rows to a friend.
  final Future<void> Function(List<LocalRecommender> rows, String contactId)
  linkRows;
}

/// A parent's people, oldest first, each friend under their current name.
List<RecommenderEntry> recommenderEntriesOf(
  RecommendedByContext data,
  String parentKind,
  String parentId,
) {
  final names = {for (final contact in data.contacts) contact.id: contact.name};
  return [
    for (final row in data.recommenders)
      if (row.parentKind == parentKind && row.parentId == parentId)
        (contactId: row.contactId, name: names[row.contactId] ?? row.name),
  ];
}

/// A parent's people as one line, names joined by ", ".
String recommendedByNames(
  RecommendedByContext data,
  String parentKind,
  String parentId,
) => [
  for (final entry in recommenderEntriesOf(data, parentKind, parentId))
    entry.name,
].join(', ');

/// The "Recommended by" field, shared by the Notes dialog, Add Show and Add
/// Recommendation: a list of people, each a friend or a name as text, as
/// the web's `RecommendedByField`. Typing lists the friends whose names
/// match and "Use … as text"; an entry links to a friend only when the user
/// picks one, because friends can share a name. Tapping an entry fixes a
/// mistake: a text entry can be linked to a friend or added as one, a
/// linked entry kept as text, and any entry removed, which never touches
/// the friend.
class RecommendedByField extends StatefulWidget {
  const RecommendedByField({
    super.key,
    required this.entries,
    required this.onChanged,
    this.onTyping,
    required this.data,
    this.excludeKind,
    this.excludeId,
  });

  final List<RecommenderEntry> entries;
  final ValueChanged<List<RecommenderEntry>> onChanged;

  /// Whether a name is typed and not yet an entry, so the host can count it
  /// as unsaved.
  final ValueChanged<bool>? onTyping;
  final RecommendedByContext data;

  /// The show or recommendation being edited, so adding a friend does not
  /// offer its own entries again.
  final String? excludeKind;
  final String? excludeId;

  @override
  State<RecommendedByField> createState() => RecommendedByFieldState();
}

class RecommendedByFieldState extends State<RecommendedByField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  /// Friends added from this field, which the screen's list predates.
  final _added = <LocalContact>[];

  List<LocalContact> get _contacts => [...widget.data.contacts, ..._added];

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      // A name typed and left counts as text, as "Use … as text" would.
      if (!_focus.hasFocus) commitTyped();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Adds what is typed as text. The host calls it before saving, so a name
  /// typed and not yet entered is kept.
  List<RecommenderEntry> commitTyped() {
    final typed = _controller.text.trim();
    if (typed.isEmpty) return widget.entries;
    final next = _with((contactId: null, name: typed));
    _controller.clear();
    widget.onTyping?.call(false);
    widget.onChanged(next);
    return next;
  }

  static bool _same(RecommenderEntry a, RecommenderEntry b) =>
      a.contactId != null || b.contactId != null
      ? a.contactId == b.contactId
      : a.name.trim().toLowerCase() == b.name.trim().toLowerCase();

  List<RecommenderEntry> _with(RecommenderEntry entry) =>
      widget.entries.any((existing) => _same(existing, entry))
      ? widget.entries
      : [...widget.entries, entry];

  String _nameOf(RecommenderEntry entry) =>
      _contacts
          .where((contact) => contact.id == entry.contactId)
          .map((contact) => contact.name)
          .firstOrNull ??
      entry.name;

  void _add(RecommenderEntry entry) {
    _controller.clear();
    widget.onTyping?.call(false);
    widget.onChanged(_with(entry));
    setState(() {});
  }

  void _replace(int index, RecommenderEntry? entry) {
    final next = [...widget.entries];
    if (entry != null &&
        !widget.entries.indexed.any(
          (item) => item.$1 != index && _same(item.$2, entry),
        )) {
      next[index] = entry;
    } else {
      next.removeAt(index);
    }
    widget.onChanged(next);
  }

  List<RecommenderEntry> get _options {
    final typed = _controller.text.trim();
    final key = typed.toLowerCase();
    final friends = [
      for (final contact in _contacts)
        if (!widget.entries.any((e) => e.contactId == contact.id) &&
            contact.name.toLowerCase().contains(key))
          contact,
    ]..sort((a, b) => a.name.compareTo(b.name));
    final asText = (contactId: null, name: typed);
    return [
      for (final contact in friends)
        (contactId: contact.id, name: contact.name),
      if (typed.isNotEmpty && !widget.entries.any((e) => _same(e, asText)))
        asText,
    ];
  }

  Future<void> _openEntry(int index) async {
    final entry = widget.entries[index];
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                _nameOf(entry),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            if (entry.contactId != null)
              ListTile(
                leading: const Icon(Icons.text_fields),
                title: const Text('Unlink from friend'),
                onTap: () => Navigator.of(context).pop('text'),
              )
            else ...[
              ListTile(
                leading: const Icon(Icons.link),
                title: const Text('Link to a friend…'),
                onTap: () => Navigator.of(context).pop('link'),
              ),
              ListTile(
                leading: const Icon(Icons.person_add_alt),
                title: const Text('Add as friend'),
                onTap: () => Navigator.of(context).pop('friend'),
              ),
            ],
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('Remove'),
              onTap: () => Navigator.of(context).pop('remove'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'text':
        _replace(index, (contactId: null, name: _nameOf(entry)));
      case 'remove':
        _replace(index, null);
      case 'link':
        final friend = await _pickFriend();
        if (friend != null) {
          _replace(index, (contactId: friend.id, name: friend.name));
        }
      case 'friend':
        await _addAsFriend(index);
    }
  }

  Future<LocalContact?> _pickFriend() {
    final friends = [..._contacts]..sort((a, b) => a.name.compareTo(b.name));
    return showDialog<LocalContact>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Link to a friend'),
        children: [
          if (friends.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text('No friends yet.'),
            ),
          for (final friend in friends)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(friend),
              child: Text(friend.name),
            ),
        ],
      ),
    );
  }

  /// Adds the entry's name as a friend, links the entry, and offers the
  /// other shows naming them.
  Future<void> _addAsFriend(int index) async {
    final entry = widget.entries[index];
    final friend = await widget.data.addFriend(entry.name.trim());
    if (friend == null || !mounted) return;
    setState(() => _added.add(friend));
    _replace(index, (contactId: friend.id, name: friend.name));
    await offerToLinkFriend(
      context: context,
      friend: friend,
      data: widget.data,
      excludeKind: widget.excludeKind,
      excludeId: widget.excludeId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final options = _focus.hasFocus ? _options : const <RecommenderEntry>[];
    final typed = _controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.entries.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (index, entry) in widget.entries.indexed)
                ActionChip(
                  key: ValueKey('recommender-${entry.contactId}-${entry.name}'),
                  avatar: Icon(
                    entry.contactId != null
                        ? Icons.person_outline
                        : Icons.text_fields,
                    size: 16,
                    color: entry.contactId != null
                        ? palette.onAccentTint
                        : palette.textSecondary,
                  ),
                  label: Text(_nameOf(entry)),
                  tooltip: entry.contactId != null ? 'Friend' : 'Name as text',
                  backgroundColor: entry.contactId != null
                      ? palette.accentTint
                      : palette.surfaceMuted,
                  side: BorderSide(
                    color: entry.contactId != null
                        ? palette.accentBorder
                        : palette.border,
                  ),
                  shape: const StadiumBorder(),
                  onPressed: () => _openEntry(index),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        TextField(
          controller: _controller,
          focusNode: _focus,
          textInputAction: TextInputAction.done,
          onChanged: (text) {
            setState(() {});
            widget.onTyping?.call(text.trim().isNotEmpty);
          },
          onSubmitted: (_) {
            final first = _options.firstOrNull;
            if (typed.isNotEmpty && first != null) _add(first);
            _focus.requestFocus();
          },
          decoration: InputDecoration(
            hintText: widget.entries.isEmpty
                ? 'Recommended by'
                : 'Add someone else',
            isDense: true,
            filled: true,
            fillColor: palette.surfaceInset,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        if (options.isNotEmpty && (typed.isNotEmpty || _contacts.isNotEmpty))
          // Counted as part of the text field, so tapping an option does not
          // first take focus away, which would add the typed text.
          TextFieldTapRegion(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Material(
                color: palette.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: palette.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: [
                      for (final option in options)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            option.contactId != null
                                ? Icons.person_outline
                                : Icons.text_fields,
                            size: 18,
                          ),
                          title: Text(
                            option.contactId != null
                                ? option.name
                                : 'Use “${option.name}” as text',
                          ),
                          onTap: () => _add(option),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Offers the shows that name [friend] as text, other than the excluded
/// one, and links the ones the user ticks. Two friends can share a first
/// name, so nothing is linked without asking, but the usual answer is all
/// of them, so every show starts ticked. The web's `LinkToFriendDialog`.
Future<void> offerToLinkFriend({
  required BuildContext context,
  required LocalContact friend,
  required RecommendedByContext data,
  String? excludeKind,
  String? excludeId,
}) async {
  final rows = [
    for (final row in textRecommendersNamed(
      data.recommenders,
      friend.name,
      excludeKind: excludeKind,
      excludeId: excludeId,
    ))
      if (data.titleOf(row) != null) row,
  ];
  if (rows.isEmpty) return;
  final ticked = await showDialog<List<LocalRecommender>>(
    context: context,
    builder: (context) =>
        LinkToFriendDialog(friend: friend, rows: rows, titleOf: data.titleOf),
  );
  if (ticked != null && ticked.isNotEmpty) {
    await data.linkRows(ticked, friend.id);
  }
}

/// "Is this Sid?": the shows that name the friend as text, each with a
/// box, all ticked to start, with "Clear all" / "Mark all". Pops the
/// ticked rows, or nothing for "Not now".
class LinkToFriendDialog extends StatefulWidget {
  const LinkToFriendDialog({
    super.key,
    required this.friend,
    required this.rows,
    required this.titleOf,
  });

  final LocalContact friend;
  final List<LocalRecommender> rows;
  final String? Function(LocalRecommender row) titleOf;

  @override
  State<LinkToFriendDialog> createState() => _LinkToFriendDialogState();
}

class _LinkToFriendDialogState extends State<LinkToFriendDialog> {
  late final List<LocalRecommender> _rows = [...widget.rows]
    ..sort((a, b) => widget.titleOf(a)!.compareTo(widget.titleOf(b)!));
  late final Set<String> _ticked = {for (final row in widget.rows) row.id};

  @override
  Widget build(BuildContext context) {
    final allTicked = _rows.every((row) => _ticked.contains(row.id));
    final name = widget.friend.name;
    return AlertDialog(
      title: Text('Is this $name?'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'These titles name $name as a recommender. Tick the ones that '
              'mean this friend.',
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() {
                  if (allTicked) {
                    _ticked.clear();
                  } else {
                    _ticked.addAll(_rows.map((row) => row.id));
                  }
                }),
                child: Text(allTicked ? 'Clear all' : 'Mark all'),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final row in _rows)
                    CheckboxListTile(
                      value: _ticked.contains(row.id),
                      onChanged: (value) => setState(() {
                        if (value ?? false) {
                          _ticked.add(row.id);
                        } else {
                          _ticked.remove(row.id);
                        }
                      }),
                      title: Text(
                        widget.titleOf(row)!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      secondary: Text(
                        row.parentKind == 'show' ? 'LIBRARY' : 'REC',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: MyTvPalette.of(context).textTertiary,
                        ),
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop([
            for (final row in _rows)
              if (_ticked.contains(row.id)) row,
          ]),
          child: const Text('Link'),
        ),
      ],
    );
  }
}
