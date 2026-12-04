/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A share code names its sender, so an import of one from someone who isn't
// a friend yet offers to add them from the code itself: the Add Friend form
// opens filled in, and the user imports again once they are saved. Flutter
// asks the same way (`import_ui.dart`), in the same words.

import { fillMessage, SHARED_MESSAGES } from "./sharedMessages";

// The Add Friend form to open, filled in from the code.
export interface FriendDraft {
  name: string;
  profileId: string;
}

export function unknownSenderPrompt(name: string): string {
  return fillMessage(SHARED_MESSAGES.shareUnknownSender, { name });
}

export function offerToAddSender(
  sender: FriendDraft,
  confirm: (message: string) => boolean = (message) => window.confirm(message),
): FriendDraft | null {
  return confirm(unknownSenderPrompt(sender.name)) ? sender : null;
}
