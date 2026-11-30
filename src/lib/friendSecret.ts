/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// What an import does when it can't open a share code because the sender
// isn't a friend yet, or is one saved without their shared secret. The
// code is encrypted with the sender's secret, so the friend needs it
// before anything they send can be read. When the sender is another
// profile in this household, the server has their secret and the import
// offers to fill it in; it is never filled in without asking. Flutter
// asks the same way (`import_ui.dart`).

import { api } from "./api";

// The Add Friend form to open, filled in from the code.
export interface FriendDraft {
  name: string;
  profileId: string;
  secret: string;
}

// Shown when Add Friend has a profile ID but no secret.
export const FRIEND_SECRET_REQUIRED =
  "Add their shared secret too. Without it, MyTV can't open the recommendations they send you.";

export type UnreadableCodeStep =
  | { kind: "addFriend"; draft: FriendDraft }
  | { kind: "error"; message: string }
  | { kind: "cancelled" };

export function unknownFriendPrompt(name: string): string {
  return (
    `This recommendation is from ${name}, who isn't in your Friend Network yet. ` +
    `Adding them takes their profile ID and shared secret, which they can copy from ` +
    `their Friend Network as a friend invite. Add them now? After adding them, you ` +
    `can click Import again.`
  );
}

export function householdFriendPrompt(name: string, alreadyFriend: boolean): string {
  return alreadyFriend
    ? `You added ${name} without their shared secret. ${name} is a profile in this ` +
        `household: fill it in for you? After saving, you can click Import again.`
    : `This recommendation is from ${name}, a profile in this household who isn't in ` +
        `your Friend Network yet. Add them? After ` +
        `adding, restart the Import.`;
}

export function missingSecretMessage(name: string): string {
  return (
    `You added ${name} without their shared secret, so this code can't be opened. ` +
    `Paste ${name}'s friend invite here to finish adding them.`
  );
}

// `alreadyFriend` is true when the sender is a friend saved without a
// secret, false when they aren't a friend at all.
export async function unreadableCodeStep(
  sender: { name: string; profileId: string; alreadyFriend: boolean },
  confirm: (message: string) => boolean = (message) => window.confirm(message),
): Promise<UnreadableCodeStep> {
  const { name, profileId, alreadyFriend } = sender;
  const householdSecret = profileId ? await api.getHouseholdSecret(profileId) : null;
  if (householdSecret) {
    return confirm(householdFriendPrompt(name, alreadyFriend))
      ? { kind: "addFriend", draft: { name, profileId, secret: householdSecret } }
      : { kind: "cancelled" };
  }
  if (alreadyFriend) return { kind: "error", message: missingSecretMessage(name) };
  return confirm(unknownFriendPrompt(name))
    ? { kind: "addFriend", draft: { name, profileId, secret: "" } }
    : { kind: "cancelled" };
}
