// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

class SyncOperation {
  const SyncOperation({
    required this.operationId,
    required this.deviceId,
    required this.profileId,
    required this.entityType,
    required this.action,
    required this.createdAt,
    this.entityId,
    this.payload,
    this.appliedAt,
    this.request,
  });

  final String operationId;
  final String deviceId;
  final String profileId;
  final String entityType;
  final String? entityId;
  final String action;
  final Map<String, Object?>? payload;
  final int createdAt;
  final int? appliedAt;
  final SyncRequestMeta? request;

  Map<String, Object?> toJson() {
    return {
      'operationId': operationId,
      'deviceId': deviceId,
      'profileId': profileId,
      'entityType': entityType,
      'entityId': entityId,
      'action': action,
      'payload': payload,
      'createdAt': createdAt,
      'appliedAt': appliedAt,
      'request': request?.toJson(),
    };
  }

  factory SyncOperation.fromJson(Map<String, Object?> json) {
    final requestJson = json['request'];
    return SyncOperation(
      operationId: json['operationId'] as String,
      deviceId: json['deviceId'] as String,
      profileId: json['profileId'] as String,
      entityType: json['entityType'] as String,
      entityId: json['entityId'] as String?,
      action: json['action'] as String,
      payload: (json['payload'] as Map?)?.cast<String, Object?>(),
      createdAt: (json['createdAt'] as num).toInt(),
      appliedAt: (json['appliedAt'] as num?)?.toInt(),
      request: requestJson is Map<String, Object?>
          ? SyncRequestMeta.fromJson(requestJson)
          : null,
    );
  }
}

class SyncRequestMeta {
  const SyncRequestMeta({this.method, this.url});

  final String? method;
  final String? url;

  Map<String, Object?> toJson() {
    return {'method': method, 'url': url};
  }

  factory SyncRequestMeta.fromJson(Map<String, Object?> json) {
    return SyncRequestMeta(
      method: json['method'] as String?,
      url: json['url'] as String?,
    );
  }
}

class SyncDevice {
  const SyncDevice({
    required this.deviceId,
    required this.accountId,
    required this.profileId,
    required this.lastPulledSequence,
    required this.createdAt,
    required this.updatedAt,
    required this.lastSeenAt,
    this.name,
  });

  final String deviceId;
  final String accountId;
  final String profileId;
  final String? name;
  final int lastPulledSequence;
  final int createdAt;
  final int updatedAt;
  final int lastSeenAt;

  factory SyncDevice.fromJson(Map<String, Object?> json) {
    return SyncDevice(
      deviceId: json['deviceId'] as String,
      accountId: json['accountId'] as String,
      profileId: json['profileId'] as String,
      name: json['name'] as String?,
      lastPulledSequence: (json['lastPulledSequence'] as num).toInt(),
      createdAt: (json['createdAt'] as num).toInt(),
      updatedAt: (json['updatedAt'] as num).toInt(),
      lastSeenAt: (json['lastSeenAt'] as num).toInt(),
    );
  }
}

class SyncPushResponse {
  const SyncPushResponse({
    required this.success,
    required this.accepted,
    required this.applied,
    required this.storedOnly,
    required this.skipped,
    required this.cursor,
    required this.deviceInactive,
    required this.snapshotRequired,
    required this.errors,
  });

  final bool success;
  final int accepted;
  final int applied;
  final int storedOnly;
  final int skipped;
  final int cursor;
  final bool deviceInactive;
  final bool snapshotRequired;
  final List<SyncPushError> errors;

  bool get needsReconcilePull => skipped > 0 || snapshotRequired;

  Set<String> get errorOperationIds => errors
      .map((error) => error.operationId)
      .whereType<String>()
      .where((operationId) => operationId.isNotEmpty)
      .toSet();

  String get errorSummary {
    final uniqueReasons = errors
        .map((error) => error.error.trim())
        .where((error) => error.isNotEmpty)
        .toSet()
        .toList();
    if (uniqueReasons.isEmpty) return 'sync operation rejected';
    if (uniqueReasons.length == 1) return uniqueReasons.single;
    return uniqueReasons.join('; ');
  }

  factory SyncPushResponse.fromJson(Map<String, Object?> json) {
    final errorsJson = json['errors'] as List<dynamic>? ?? <dynamic>[];
    return SyncPushResponse(
      success: (json['success'] as bool?) ?? false,
      accepted: (json['accepted'] as num?)?.toInt() ?? 0,
      applied: (json['applied'] as num?)?.toInt() ?? 0,
      storedOnly: (json['storedOnly'] as num?)?.toInt() ?? 0,
      skipped: (json['skipped'] as num?)?.toInt() ?? 0,
      cursor: (json['cursor'] as num?)?.toInt() ?? 0,
      deviceInactive: (json['deviceInactive'] as bool?) ?? false,
      snapshotRequired: (json['snapshotRequired'] as bool?) ?? false,
      errors: errorsJson
          .whereType<Map<String, Object?>>()
          .map(SyncPushError.fromJson)
          .toList(),
    );
  }
}

class SyncPushError {
  const SyncPushError({required this.operationId, required this.error});

  final String? operationId;
  final String error;

  factory SyncPushError.fromJson(Map<String, Object?> json) {
    return SyncPushError(
      operationId: json['operationId'] as String?,
      error: json['error'] as String? ?? 'Unknown sync error',
    );
  }
}

class PullSyncResponse {
  const PullSyncResponse({
    required this.success,
    required this.cursor,
    required this.latestSequence,
    required this.hasMore,
    required this.snapshotRequired,
    required this.deviceInactive,
    required this.operations,
    this.firstRetainedSequence,
  });

  final bool success;
  final int cursor;
  final int latestSequence;
  final bool hasMore;
  final int? firstRetainedSequence;
  final bool snapshotRequired;
  final bool deviceInactive;
  final List<SyncOperationWithSequence> operations;

  factory PullSyncResponse.fromJson(Map<String, Object?> json) {
    final ops = (json['operations'] as List<dynamic>? ?? <dynamic>[])
        .whereType<Map<String, Object?>>()
        .map(SyncOperationWithSequence.fromJson)
        .toList();

    return PullSyncResponse(
      success: (json['success'] as bool?) ?? false,
      cursor: (json['cursor'] as num).toInt(),
      latestSequence: (json['latestSequence'] as num).toInt(),
      hasMore: (json['hasMore'] as bool?) ?? false,
      firstRetainedSequence: (json['firstRetainedSequence'] as num?)?.toInt(),
      snapshotRequired: (json['snapshotRequired'] as bool?) ?? false,
      deviceInactive: (json['deviceInactive'] as bool?) ?? false,
      operations: ops,
    );
  }
}

class SyncOperationWithSequence extends SyncOperation {
  const SyncOperationWithSequence({
    required super.operationId,
    required super.deviceId,
    required super.profileId,
    required super.entityType,
    required super.action,
    required super.createdAt,
    required this.sequence,
    required this.receivedAt,
    super.entityId,
    super.payload,
    super.appliedAt,
    super.request,
  });

  final int sequence;
  final int receivedAt;

  factory SyncOperationWithSequence.fromJson(Map<String, Object?> json) {
    final base = SyncOperation.fromJson(json);
    return SyncOperationWithSequence(
      operationId: base.operationId,
      deviceId: base.deviceId,
      profileId: base.profileId,
      entityType: base.entityType,
      action: base.action,
      createdAt: base.createdAt,
      entityId: base.entityId,
      payload: base.payload,
      appliedAt: base.appliedAt,
      request: base.request,
      sequence: (json['sequence'] as num).toInt(),
      receivedAt: (json['receivedAt'] as num).toInt(),
    );
  }
}
