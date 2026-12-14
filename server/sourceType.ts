/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { SourceRow } from "./db/types";

// A source is streaming or over the air. The source routes refuse any other
// type and sync skips the change; a restore reads one as streaming rather
// than refuse the backup over it.

export const SOURCE_TYPES: ReadonlyArray<SourceRow["type"]> = ["streaming", "ota"];

/** The source type as sent, or null when it is not one. */
export function readSourceType(value: unknown): SourceRow["type"] | null {
  return SOURCE_TYPES.find((type) => type === value) ?? null;
}
