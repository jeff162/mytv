// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/local_models.dart';

class ContactMutationService {
  ContactMutationService({
    required this.database,
    required this.profileIdProvider,
    Uuid? uuid,
  }) : _uuid = uuid ?? const Uuid();

  final LocalDatabase database;
  final Future<String?> Function() profileIdProvider;
  final Uuid _uuid;

  /// Adds a friend and returns them.
  Future<LocalContact> createContact({
    required String name,
    required String? friendProfileId,
  }) async {
    final profileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final now = DateTime.now().millisecondsSinceEpoch;
    final contactId = _uuid.v4();
    final operationId = _uuid.v4();
    final payload = <String, Object?>{
      'id': contactId,
      'profileId': profileId,
      'name': name,
      'friendProfileId': friendProfileId,
      'updatedAt': now,
    };

    final contact = LocalContact(
      id: contactId,
      profileId: profileId,
      name: name,
      updatedAt: now,
      friendProfileId: friendProfileId,
      rawJson: jsonEncode(payload),
    );
    await database.transaction(() async {
      await database.upsertContact(contact);

      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: operationId,
          profileId: profileId,
          entityType: 'contact',
          entityId: contactId,
          action: 'create',
          payloadJson: jsonEncode(payload),
          createdAt: now,
        ),
      );
    });
    return contact;
  }

  Future<void> updateContact(
    LocalContact contact, {
    required String name,
    required String? friendProfileId,
  }) async {
    final changes = <String, Object?>{
      if (name != contact.name) 'name': name,
      if (friendProfileId != contact.friendProfileId)
        'friendProfileId': friendProfileId,
    };
    // Nothing changed, so there is nothing to save or send.
    if (changes.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, Object?>{
      ..._storedFields(contact),
      'id': contact.id,
      'profileId': contact.profileId,
      'name': name,
      'friendProfileId': friendProfileId,
      'updatedAt': now,
    };
    // Only what changed is sent, as for every update.
    final operation = <String, Object?>{
      'id': contact.id,
      'profileId': contact.profileId,
      ...changes,
      'updatedAt': now,
    };

    await database.transaction(() async {
      await database.upsertContact(
        LocalContact(
          id: contact.id,
          profileId: contact.profileId,
          name: name,
          updatedAt: now,
          friendProfileId: friendProfileId,
          rawJson: jsonEncode(payload),
        ),
      );

      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: contact.profileId,
          entityType: 'contact',
          entityId: contact.id,
          action: 'update',
          payloadJson: jsonEncode(operation),
          createdAt: now,
        ),
      );
    });
  }

  Future<void> deleteContact(LocalContact contact) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await database.transaction(() async {
      await database.deleteEntity(table: 'contacts', id: contact.id);
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: _uuid.v4(),
          profileId: contact.profileId,
          entityType: 'contact',
          entityId: contact.id,
          action: 'delete',
          payloadJson: jsonEncode({
            'id': contact.id,
            'profileId': contact.profileId,
            'updatedAt': now,
          }),
          createdAt: now,
        ),
      );
    });
  }
}

/// The contact's stored row, so fields this edit does not touch are kept.
Map<String, Object?> _storedFields(LocalContact contact) {
  final raw = contact.rawJson;
  if (raw == null || raw.isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return decoded.cast<String, Object?>();
  } on FormatException {
    // An unreadable row keeps only the fields set here.
  }
  return const {};
}
