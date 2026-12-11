// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../local/local_models.dart';

// Before it sends its queued changes, a device compares each with the
// server's current row. Most changes that meet a change from elsewhere are
// settled by rule on the server: the farther watch position wins, and for
// fields without a version the newest edit wins. The rest are collisions
// for the user to decide, held back until they do
// (ADR-022 in docs/decisions.md):
//
//   - a source's details, availability or links changed here and elsewhere
//     since this device's copy (their versions differ);
//   - an update to a row deleted elsewhere;
//   - a delete of a row edited elsewhere since.
//
// The server refuses the same three as conflicts (`COLLISION_REASONS` in
// server/routes/sync.ts) when one lands while the device is syncing. The
// two lists must match: a kind only the server finds would be retried
// forever.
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

/// A held change's collision: what kind, which version groups (for
/// [SyncCollisionKind.changedElsewhere]) and the server's row as it stood
/// when last compared, or null when it is gone.
class SyncCollision {
  const SyncCollision({
    required this.kind,
    this.groups = const [],
    this.remote,
  });

  final SyncCollisionKind kind;
  final List<String> groups;
  final Map<String, Object?>? remote;

  String toJsonText() => jsonEncode({
    'kind': kind.name,
    if (groups.isNotEmpty) 'groups': groups,
    'remote': remote,
  });

  static SyncCollision? fromJsonText(String? text) {
    if (text == null) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      final kind = SyncCollisionKind.values
          .where((value) => value.name == json['kind'])
          .firstOrNull;
      if (kind == null) return null;
      final remote = json['remote'];
      return SyncCollision(
        kind: kind,
        groups: [
          for (final group in (json['groups'] as List? ?? const []))
            if (group is String) group,
        ],
        remote: remote is Map ? remote.cast<String, Object?>() : null,
      );
    } on FormatException {
      return null;
    }
  }
}

/// What comparing a queued change with the server's row found.
sealed class QueuedChangeCheck {
  const QueuedChangeCheck();
}

/// Nothing collides: send it as it is.
class SendAsIs extends QueuedChangeCheck {
  const SendAsIs();
}

/// It collides: hold it for the user.
class HoldForUser extends QueuedChangeCheck {
  const HoldForUser(this.collision);
  final SyncCollision collision;
}

/// The server already has everything it would change (another device made
/// the same change, say): drop it.
class AlreadyOnServer extends QueuedChangeCheck {
  const AlreadyOnServer();
}

/// Part of it is already on the server: send only [payload], the rest.
class SendTrimmed extends QueuedChangeCheck {
  const SendTrimmed(this.payload);
  final Map<String, Object?> payload;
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

/// Compares [item] with [remote], the server's current row for it (null
/// when the server has none). [createdHere] says an earlier queued change
/// creates the row, so its absence on the server is expected.
QueuedChangeCheck checkQueuedChange(
  LocalSyncQueueItem item, {
  required Map<String, Object?>? remote,
  required bool createdHere,
}) {
  final action = item.action.toLowerCase();
  if (action == 'delete') {
    if (remote == null) return const SendAsIs();
    final remoteUpdatedAt = _asInt(remote['updatedAt']);
    return remoteUpdatedAt != null && remoteUpdatedAt > item.createdAt
        ? HoldForUser(
            SyncCollision(
              kind: SyncCollisionKind.editedElsewhere,
              remote: remote,
            ),
          )
        : const SendAsIs();
  }
  if (action != 'update') return const SendAsIs();
  if (remote == null) {
    return createdHere
        ? const SendAsIs()
        : const HoldForUser(
            SyncCollision(kind: SyncCollisionKind.deletedElsewhere),
          );
  }
  final entityType = item.entityType.toLowerCase();
  if (entityType != 'source' && entityType != 'sources') {
    return const SendAsIs();
  }
  return _checkSourceUpdate(item, remote);
}

QueuedChangeCheck _checkSourceUpdate(
  LocalSyncQueueItem item,
  Map<String, Object?> remote,
) {
  final payload = _decode(item.payloadJson);
  if (payload == null) return const SendAsIs();
  final baseVersions = payload['baseVersions'];
  if (baseVersions is! Map) return const SendAsIs();

  final colliding = <String>[];
  final alreadyThere = <String>[];
  for (final MapEntry(key: group, value: base) in baseVersions.entries) {
    final fields = sourceVersionGroups[group];
    final remoteVersion = _asInt(remote[_sourceVersionColumns[group]]);
    if (fields == null || remoteVersion == null) continue;
    if (remoteVersion == _asInt(base)) continue;
    // Only the fields the change carries: those are what it would write.
    final same = fields
        .where(payload.containsKey)
        .every(
          (field) => _sameSourceValue(field, payload[field], remote[field]),
        );
    (same ? alreadyThere : colliding).add(group as String);
  }

  if (colliding.isNotEmpty) {
    return HoldForUser(
      SyncCollision(
        kind: SyncCollisionKind.changedElsewhere,
        groups: colliding,
        remote: remote,
      ),
    );
  }
  if (alreadyThere.isEmpty) return const SendAsIs();
  final trimmed = <String, Object?>{...payload};
  final trimmedBase = <String, Object?>{
    ...baseVersions.cast<String, Object?>(),
  };
  for (final group in alreadyThere) {
    trimmedBase.remove(group);
    for (final field in sourceVersionGroups[group]!) {
      trimmed.remove(field);
    }
  }
  if (trimmedBase.isEmpty) return const AlreadyOnServer();
  trimmed['baseVersions'] = trimmedBase;
  return SendTrimmed(trimmed);
}

/// [remote] as it will stand once [payload], a source update sent before
/// the change being compared, lands: its fields written and the version of
/// each group it carries one higher, as the server bumps it. Two edits
/// made here in a row chain their versions (the second is based on the
/// version the first will produce), so the second is compared with this
/// rather than the server's row as read, or it would look like a
/// collision.
Map<String, Object?> sourceRowAfter(
  Map<String, Object?> remote,
  Map<String, Object?> payload,
) {
  final baseVersions = payload['baseVersions'];
  if (baseVersions is! Map) return remote;
  final next = <String, Object?>{...remote};
  for (final group in baseVersions.keys) {
    final fields = sourceVersionGroups[group];
    final column = _sourceVersionColumns[group];
    if (fields == null || column == null) continue;
    for (final field in fields) {
      if (payload.containsKey(field)) next[field] = payload[field];
    }
    next[column] = (_asInt(remote[column]) ?? 0) + 1;
  }
  return next;
}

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

  /// The server's row as last compared; null when it is gone.
  final Map<String, Object?>? remote;
}

/// What "Keep this" sends for a source whose held changes collide
/// with changes made elsewhere: one update with this device's current
/// values of every group the held changes touch ([groups]), each based on
/// [remote]'s version, so the server takes it as a current edit. A later
/// change elsewhere moves the version on, and the next comparison holds
/// it again.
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
/// Two suspensions are the same outcome whenever each began, so the server
/// keeps the date it has, when the source was first suspended. The server
/// judges a change it is sent the same way (`src/lib/sourceVersions.ts`).
bool _sameSourceValue(String field, Object? local, Object? remote) {
  if (field == 'isActive') return _asBool(local) == _asBool(remote);
  if (field == 'suspendedAt') return (local == null) == (remote == null);
  return local == remote;
}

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
