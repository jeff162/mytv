/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// What the Share sheet's Household tab says about recipients who already
// have a show. The Flutter sheet words these the same way
// (`share_sheet.dart`).

// "Alice", "Alice and Bob", "Alice, Bob and Carol".
export function joinNames(names: string[]): string {
  if (names.length <= 1) return names.join("");
  return `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}`;
}

// The mark on a show that picked recipients already have.
export function alreadyHasLabel(names: string[]): string {
  return `${joinNames(names)} ${names.length === 1 ? "has" : "have"} this`;
}

// The message after a household send: who it went to, and who was left
// out because they already had every show.
export function householdSendMessage(sentNames: string[], skippedNames: string[]): string {
  const skipped =
    skippedNames.length > 0
      ? `${joinNames(skippedNames)} already ${skippedNames.length === 1 ? "has" : "have"} all of these`
      : "";
  if (sentNames.length === 0) return `${skipped}, so nothing was sent.`;
  const sent = `Sent to ${joinNames(sentNames)}.`;
  return skipped ? `${sent} ${skipped}.` : sent;
}
