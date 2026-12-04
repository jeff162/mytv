/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// A share code names its sender, so an import of one from someone who isn't
// a friend yet offers to add them from the code itself: the Add Friend form
// opens filled in, and the user imports again once they are saved. Flutter
// asks the same way (`import_ui.dart`).

// The Add Friend form to open, filled in from the code.
export interface FriendDraft {
  name: string;
  profileId: string;
}

export function unknownSenderPrompt(name: string): string {
  return (
    `This recommendation is from ${name}, who isn't in your Friend Network yet. ` +
    `Add them? After adding them, you can click Import again.`
  );
}

export function offerToAddSender(
  sender: FriendDraft,
  confirm: (message: string) => boolean = (message) => window.confirm(message),
): FriendDraft | null {
  return confirm(unknownSenderPrompt(sender.name)) ? sender : null;
}
