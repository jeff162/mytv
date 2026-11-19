// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../shows/show_payload_helper.dart';
import '../shows/show_rating.dart';
import '../sync/sync_collisions.dart';
import '../theme/mytv_palette.dart';
import '../theme/mytv_theme.dart';
import '../theme/web_widgets.dart';

/// The user's answer to a held collision.
enum SyncCollisionChoice { keepThisDevice, useOther }

/// Asks the user to decide one row's held changes: keep this device's
/// version or use the other, with both in view. Unlike the reset prompt it
/// can be closed without choosing, because a held change waits safely:
/// only that change is held back and everything else syncs.
///
/// [onChoose] carries out the choice and returns whether it worked; on
/// failure the dialog stays open to try again. [sourceName] names a
/// source by id, for a source's links. Resolves to whether a choice was
/// made.
Future<bool> showSyncCollisionDialog({
  required BuildContext context,
  required HeldRow row,
  required String? Function(String id) sourceName,
  required Future<bool> Function(SyncCollisionChoice choice) onChoose,
}) async {
  final decided = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) => _SyncCollisionDialog(
      row: row,
      sourceName: sourceName,
      onChoose: onChoose,
    ),
  );
  return decided ?? false;
}

/// One line of the comparison: a field and its value in each version, or
/// null where that version has no value. A deleted version shows as
/// deleted instead of lines.
@immutable
class CollisionField {
  const CollisionField(this.label, this.thisDevice, this.other);

  final String label;
  final String? thisDevice;
  final String? other;

  @override
  bool operator ==(Object other) =>
      other is CollisionField &&
      other.label == label &&
      other.thisDevice == thisDevice &&
      other.other == this.other;

  @override
  int get hashCode => Object.hash(label, thisDevice, other);

  @override
  String toString() => 'CollisionField($label, $thisDevice, $other)';
}

/// The fields to compare for [row]. For a source changed in both places,
/// only the groups that collide, and of those the fields that differ
/// (all of them if none does, so the comparison is never empty). When one
/// side deleted the row, the other side's fields that have a value.
@visibleForTesting
List<CollisionField> collisionFields(
  HeldRow row, {
  required String? Function(String id) sourceName,
}) {
  final fields = switch (row.entityType) {
    'show' => _showFields,
    'source' => _sourceFields(sourceName),
    'recommendation' => _recommendationFields,
    'contact' => _contactFields,
    _ => const <_Field>[],
  };
  final relevant = row.kind == SyncCollisionKind.changedElsewhere
      ? fields
            .where(
              (field) =>
                  field.group == null || row.groups.contains(field.group),
            )
            .toList()
      : fields;
  final lines = [
    for (final field in relevant)
      CollisionField(
        field.label,
        row.local == null ? null : field.read(row.local!),
        row.remote == null ? null : field.read(row.remote!),
      ),
  ];
  if (row.kind == SyncCollisionKind.changedElsewhere) {
    final differing = [
      for (final line in lines)
        if (line.thisDevice != line.other) line,
    ];
    return differing.isEmpty ? lines : differing;
  }
  return [
    for (final line in lines)
      if ((line.thisDevice ?? line.other) != null) line,
  ];
}

class _Field {
  const _Field(this.label, this.read, {this.group});

  final String label;
  final String? Function(Map<String, Object?> row) read;

  /// The source version group the field belongs to.
  final String? group;
}

String? _text(Object? value) {
  final text = ShowPayloadHelper.asStringValue(value)?.trim();
  return text == null || text.isEmpty ? null : text;
}

bool? _flag(Object? value) => switch (value) {
  bool() => value,
  num() => value != 0,
  _ => null,
};

final _showFields = <_Field>[
  _Field('Last watched', ShowPayloadHelper.lastWatchedEpisodeLabel),
  _Field('Service', (row) => _text(row['service'])),
  _Field(
    'Rating',
    (row) => ratingLabel(ShowPayloadHelper.asIntValue(row['rating'])),
  ),
  _Field(
    'Suggest to others',
    (row) => _flag(row['suggestToOthers']) ?? false ? 'Yes' : null,
  ),
  _Field('Comments', (row) => _text(row['comments'])),
  _Field('Archived', (row) => _flag(row['isArchived']) ?? false ? 'Yes' : null),
];

List<_Field> _sourceFields(String? Function(String id) sourceName) {
  String? linked(Object? id) {
    final text = _text(id);
    return text == null ? null : sourceName(text) ?? text;
  }

  return [
    _Field('Name', (row) => _text(row['name']), group: 'details'),
    _Field('Type', (row) => _text(row['type']), group: 'details'),
    _Field('Network', (row) => _text(row['networkName']), group: 'details'),
    _Field(
      'Status',
      (row) => _flag(row['isActive']) ?? true ? 'Active' : 'Suspended',
      group: 'availability',
    ),
    _Field(
      'Same as',
      (row) => linked(row['aliasForSourceId']),
      group: 'relationships',
    ),
    _Field(
      'Provided by',
      (row) => linked(row['providedBySourceId']),
      group: 'relationships',
    ),
  ];
}

final _recommendationFields = <_Field>[
  _Field('From', (row) => _text(row['recommender'])),
  _Field('Service', (row) => _text(row['service'])),
  _Field('Notes', (row) => _text(row['notes'])),
];

final _contactFields = <_Field>[_Field('Name', (row) => _text(row['name']))];

class _SyncCollisionDialog extends StatefulWidget {
  const _SyncCollisionDialog({
    required this.row,
    required this.sourceName,
    required this.onChoose,
  });

  final HeldRow row;
  final String? Function(String id) sourceName;
  final Future<bool> Function(SyncCollisionChoice choice) onChoose;

  @override
  State<_SyncCollisionDialog> createState() => _SyncCollisionDialogState();
}

class _SyncCollisionDialogState extends State<_SyncCollisionDialog> {
  SyncCollisionChoice? _busy;

  Future<void> _choose(SyncCollisionChoice choice) async {
    setState(() => _busy = choice);
    final done = await widget.onChoose(choice);
    if (!mounted) return;
    if (done) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final name =
        _text(row.local?['title']) ??
        _text(row.local?['name']) ??
        _text(row.remote?['title']) ??
        _text(row.remote?['name']);
    final thing = name == null ? 'This ${_noun(row.entityType)}' : '"$name"';
    final (title, body) = switch (row.kind) {
      SyncCollisionKind.changedElsewhere => (
        '$thing was changed elsewhere',
        'and was also changed on this device. Choose which version to keep.',
      ),
      SyncCollisionKind.deletedElsewhere => (
        '$thing was deleted elsewhere',
        'and was changed on this device after that. Keep this version to '
            'bring it back, or use the server\'s version to delete it here '
            'too.',
      ),
      SyncCollisionKind.editedElsewhere => (
        '$thing was changed elsewhere',
        'and was deleted on this device after that. Keep this choice to '
            'delete it everywhere, or use the server\'s version to bring it '
            'back here.',
      ),
    };
    final fields = collisionFields(row, sourceName: widget.sourceName);
    final busy = _busy != null;

    final palette = MyTvPalette.of(context);
    return WebDialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: palette.warning.background,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              Icons.sync_problem,
              size: 22,
              color: palette.warning.foreground,
            ),
          ),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.625,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 20),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Expanded(
                  child: _VersionCard(
                    heading: 'This device',
                    deleted: row.local == null,
                    lines: [
                      for (final field in fields)
                        (field.label, field.thisDevice),
                    ],
                  ),
                ),
                Expanded(
                  child: _VersionCard(
                    heading: 'Server',
                    deleted: row.remote == null,
                    lines: [
                      for (final field in fields) (field.label, field.other),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: DialogButton(
                  label: "Keep this",
                  busy: _busy == SyncCollisionChoice.keepThisDevice,
                  onPressed: busy
                      ? null
                      : () => _choose(SyncCollisionChoice.keepThisDevice),
                ),
              ),
              Expanded(
                child: DialogButton(
                  label: "Use server's version",
                  busy: _busy == SyncCollisionChoice.useOther,
                  onPressed: busy
                      ? null
                      : () => _choose(SyncCollisionChoice.useOther),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _noun(String entityType) => switch (entityType) {
    'recommendation' => 'recommendation',
    'contact' => 'friend',
    _ => entityType,
  };
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({
    required this.heading,
    required this.deleted,
    required this.lines,
  });

  final String heading;
  final bool deleted;
  final List<(String, String?)> lines;

  @override
  Widget build(BuildContext context) {
    final palette = MyTvPalette.of(context);
    final labelStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: palette.textTertiary,
    );
    final valueStyle = TextStyle(fontSize: 14, color: palette.textStrong);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceMuted,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            heading.toUpperCase(),
            style: labelStyle.copyWith(letterSpacing: 0.8),
          ),
          if (deleted)
            Text(
              'Deleted',
              style: valueStyle.copyWith(
                fontWeight: FontWeight.w700,
                color: palette.danger,
              ),
            )
          else
            for (final (label, value) in lines)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: labelStyle),
                  Text(
                    value ?? '—',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: valueStyle,
                  ),
                ],
              ),
        ],
      ),
    );
  }
}
