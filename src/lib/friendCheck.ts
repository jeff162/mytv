/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { fillMessage, SHARED_MESSAGES } from "./sharedMessages";
import type { Contact } from "./types";

// Why a friend with this profile id can't be added, or null when they can:
// a profile can't add itself, and a friend already in the network isn't
// added twice. Checked when an invite is imported, so the user hears at once,
// and again on Save. Flutter checks the same way (`addFriendRefusal`).
export function addFriendRefusal(
  friendProfileId: string | null | undefined,
  ownProfileId: string | null | undefined,
  contacts: Contact[],
): string | null {
  const id = friendProfileId?.trim();
  if (!id) return null;
  if (ownProfileId && id === ownProfileId) return SHARED_MESSAGES.friendSelf;
  const existing = contacts.find((contact) => contact.friendProfileId === id);
  return existing ? fillMessage(SHARED_MESSAGES.friendExists, { name: existing.name }) : null;
}
