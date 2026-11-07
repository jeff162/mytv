// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../local/local_models.dart';

// Before it sends its queued changes, a device compares each with the
// server's current row. Most changes that meet a change from elsewhere are
// settled by rule on the server: the farther watch position wins, and for
// fields without a version the newest edit wins. The rest are collisions
// for the user to decide, held back until they do
// (docs/backlog/local-first-sync.md, "Decisions"):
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
/// (`server/services/syncApplier.ts`).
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

// The server stores availability as 0/1; devices send a bool.
bool _sameSourceValue(String field, Object? local, Object? remote) {
  if (field == 'isActive') return _asBool(local) == _asBool(remote);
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
