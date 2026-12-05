// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../generated/shared_messages.dart';
import '../local/local_models.dart';

/// Why a friend with [friendProfileId] can't be added, or null when they
/// can: a profile can't add itself, and a friend already in the network
/// isn't added twice. Checked when an invite is imported, so the user hears
/// at once, and again on Save. The web's `addFriendRefusal`
/// (`src/lib/friendCheck.ts`).
String? addFriendRefusal({
  required String friendProfileId,
  required String? ownProfileId,
  required Iterable<LocalContact> contacts,
}) {
  final id = friendProfileId.trim();
  if (id.isEmpty) return null;
  if (id == ownProfileId) return SharedMessages.friendSelf;
  final existing = contacts
      .where((contact) => contact.friendProfileId == id)
      .firstOrNull;
  return existing == null ? null : SharedMessages.friendExists(existing.name);
}
