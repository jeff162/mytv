/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import messages from "../../shared/messages.json";

// Messages the server, the web app and Flutter word the same. Edit
// shared/messages.json, then run `npm run gen:shared-messages` to update
// Flutter's copy.
export const SHARED_MESSAGES = messages;

// Fills a message's `{name}` placeholders.
export function fillMessage(template: string, values: Record<string, string | number>): string {
  return template.replace(/\{(\w+)\}/g, (whole, key: string) =>
    key in values ? String(values[key]) : whole,
  );
}
