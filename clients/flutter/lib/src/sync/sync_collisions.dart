// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

// Most changes that meet a change from elsewhere are settled by rule on the
// server: the farther watch position wins, and for fields without a version
// the newest edit wins. The rest are collisions for the user to decide
// ("Pull, then push" in docs/architecture.md):
//
//   - a source's details, availability or links changed here and elsewhere
//     since this device's copy (their versions differ);
//   - an update to a row deleted elsewhere;
//   - a delete of a row edited elsewhere since.
//
// The server finds them (`COLLISION_REASONS` in server/routes/sync.ts) and
// refuses the change with its current row. The device keeps both: the change
// stays queued, marked as held, and is sent again on each sync, so one whose
// collision has gone (the other device made the same change) is taken.
//
// The user decides one row at a time ([HeldRow]). "Keep this"
// replaces the row's held changes with one the server will now accept:
// a source update based on the server's versions ([keptSourceUpdate]), a
// create of the whole row for a row deleted elsewhere, or the delete
// again for a row edited elsewhere, each stamped now so it is newer than
// the change it overrides. "Use server's version" drops them and takes the
// server's row.

enum SyncCollisionKind {
  /// The same part of the row was changed elsewhere.
  changedElsewhere,

  /// This device changed a row that was deleted elsewhere.
  deletedElsewhere,

  /// This device deleted a row that was changed elsewhere.
  editedElsewhere,
}

/// What a held change collided with: the server's row when it last refused
/// the change, or null when the row is gone.
class SyncCollision {
  const SyncCollision({this.remote});

  final Map<String, Object?>? remote;

  String toJsonText() => jsonEncode({'remote': remote});

  static SyncCollision? fromJsonText(String? text) {
    final remote = _decode(text)?['remote'];
    return text == null
        ? null
        : SyncCollision(
            remote: remote is Map ? remote.cast<String, Object?>() : null,
          );
  }
}

/// The fields of each source version group, as the server versions them
/// (`src/lib/sourceVersions.ts`).
const sourceVersionGroups = <String, List<String>>{
  'details': ['name', 'type', 'networkName'],
  'availability': ['isActive', 'suspendedAt'],
  'relationships': ['aliasForSourceId', 'providedBySourceId'],
};

const _sourceVersionColumns = {
  'details': 'detailsVersion',
  'availability': 'availabilityVersion',
  'relationships': 'relationshipVersion',
};

/// One row's held changes, decided together: the user keeps this device's
/// version or uses the other.
class HeldRow {
  const HeldRow({
    required this.entityType,
    required this.entityId,
    required this.kind,
    required this.groups,
    required this.local,
    required this.remote,
  });

  /// `show`, `source`, `recommendation` or `contact`.
  final String entityType;
  final String entityId;

  /// [SyncCollisionKind.editedElsewhere] when this device deleted the row,
  /// [SyncCollisionKind.deletedElsewhere] when the server no longer has it,
  /// and [SyncCollisionKind.changedElsewhere] otherwise.
  final SyncCollisionKind kind;

  /// The source version groups the held changes touch, which include the
  /// colliding ones.
  final List<String> groups;

  /// This device's row, with its stored payload's fields; null when this
  /// device deleted it.
  final Map<String, Object?>? local;

  /// The server's row as it last sent it; null when it is gone.
  final Map<String, Object?>? remote;
}

/// What "Keep this" sends for a source whose held changes collide
/// with changes made elsewhere: one update with this device's current
/// values of every group the held changes touch ([groups]), each based on
/// [remote]'s version, so the server takes it as a current edit. A later
/// change elsewhere moves the version on, and the server refuses it
/// again.
Map<String, Object?> keptSourceUpdate({
  required Map<String, Object?> local,
  required Map<String, Object?> remote,
  required Iterable<String> groups,
  required int at,
}) {
  final payload = <String, Object?>{
    'id': local['id'],
    'profileId': local['profileId'],
  };
  final baseVersions = <String, Object?>{};
  for (final group in groups) {
    final fields = sourceVersionGroups[group];
    final column = _sourceVersionColumns[group];
    if (fields == null || column == null) continue;
    for (final field in fields) {
      payload[field] = field == 'isActive'
          ? _asBool(local[field])
          : local[field];
    }
    baseVersions[group] = _asInt(remote[column]);
  }
  payload['baseVersions'] = baseVersions;
  payload['updatedAt'] = at;
  return payload;
}

// The server stores availability as 0/1; devices send a bool.
bool? _asBool(Object? value) => switch (value) {
  bool() => value,
  num() => value != 0,
  _ => null,
};

int? _asInt(Object? value) => switch (value) {
  int() => value,
  num() => value.toInt(),
  String() => int.tryParse(value),
  _ => null,
};

Map<String, Object?>? _decode(String? payloadJson) {
  if (payloadJson == null) return null;
  try {
    final decoded = jsonDecode(payloadJson);
    return decoded is Map ? decoded.cast<String, Object?>() : null;
  } on FormatException {
    return null;
  }
}
