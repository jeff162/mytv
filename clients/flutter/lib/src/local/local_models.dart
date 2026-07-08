// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

class LocalShow {
  const LocalShow({
    required this.id,
    required this.profileId,
    required this.title,
    required this.status,
    required this.updatedAt,
    this.service,
    this.isArchived = false,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String title;
  final String status;
  final String updatedAt;
  final String? service;
  final bool isArchived;
  final String? rawJson;

  factory LocalShow.fromRow(Map<String, Object?> row) {
    return LocalShow(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      title: row['title'] as String,
      status: row['status'] as String,
      updatedAt: row['updatedAt'] as String,
      service: row['service'] as String?,
      isArchived: row['isArchived'] == 1 || row['isArchived'] == true,
      rawJson: row['rawJson'] as String?,
    );
  }
}

class LocalSource {
  const LocalSource({
    required this.id,
    required this.profileId,
    required this.name,
    required this.type,
    required this.isActive,
    required this.updatedAt,
    this.detailsVersion = 1,
    this.availabilityVersion = 1,
    this.relationshipVersion = 1,
    this.networkName,
    this.aliasForSourceId,
    this.providedBySourceId,
    this.suspendedAt,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String name;
  final String type;
  final bool isActive;
  final String updatedAt;
  final int detailsVersion;
  final int availabilityVersion;
  final int relationshipVersion;
  final String? networkName;
  final String? aliasForSourceId;
  final String? providedBySourceId;
  final String? suspendedAt;
  final String? rawJson;

  factory LocalSource.fromRow(Map<String, Object?> row) {
    return LocalSource(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      name: row['name'] as String,
      type: row['type'] as String,
      isActive: row['isActive'] == 1 || row['isActive'] == true,
      updatedAt: row['updatedAt'] as String,
      detailsVersion: _asInt(row['detailsVersion']) ?? 1,
      availabilityVersion: _asInt(row['availabilityVersion']) ?? 1,
      relationshipVersion: _asInt(row['relationshipVersion']) ?? 1,
      networkName: row['networkName'] as String?,
      aliasForSourceId: row['aliasForSourceId'] as String?,
      providedBySourceId: row['providedBySourceId'] as String?,
      suspendedAt: row['suspendedAt'] as String?,
      rawJson: row['rawJson'] as String?,
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

class LocalRecommendation {
  const LocalRecommendation({
    required this.id,
    required this.profileId,
    required this.title,
    required this.updatedAt,
    this.recommender,
    this.notes,
    this.service,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String title;
  final String updatedAt;
  final String? recommender;
  final String? notes;
  final String? service;
  final String? rawJson;

  factory LocalRecommendation.fromRow(Map<String, Object?> row) {
    return LocalRecommendation(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      title: row['title'] as String,
      updatedAt: row['updatedAt'] as String,
      recommender: row['recommender'] as String?,
      notes: row['notes'] as String?,
      service: row['service'] as String?,
      rawJson: row['rawJson'] as String?,
    );
  }
}

class LocalContact {
  const LocalContact({
    required this.id,
    required this.profileId,
    required this.name,
    required this.updatedAt,
    this.friendProfileId,
    this.secret,
    this.rawJson,
  });

  final String id;
  final String profileId;
  final String name;
  final String updatedAt;
  final String? friendProfileId;
  final String? secret;
  final String? rawJson;

  factory LocalContact.fromRow(Map<String, Object?> row) {
    return LocalContact(
      id: row['id'] as String,
      profileId: row['profileId'] as String,
      name: row['name'] as String,
      updatedAt: row['updatedAt'] as String,
      friendProfileId: row['friendProfileId'] as String?,
      secret: row['secret'] as String?,
      rawJson: row['rawJson'] as String?,
    );
  }
}

class LocalSyncQueueItem {
  const LocalSyncQueueItem({
    required this.operationId,
    required this.profileId,
    required this.entityType,
    required this.action,
    required this.createdAt,
    this.entityId,
    this.payloadJson,
    this.appliedAt,
  });

  final String operationId;
  final String profileId;
  final String entityType;
  final String action;
  final String createdAt;
  final String? entityId;
  final String? payloadJson;
  final String? appliedAt;
}

class LocalEntityCounts {
  const LocalEntityCounts({
    required this.shows,
    required this.sources,
    required this.recommendations,
    required this.contacts,
    required this.queuedOperations,
  });

  final int shows;
  final int sources;
  final int recommendations;
  final int contacts;
  final int queuedOperations;
}
