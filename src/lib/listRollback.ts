/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// For the optimistic mutators in LibraryContext and RecsContext: a failed
// save undoes only its own change, so it does not wind back another change
// made to the list while it was in flight.

// Returns [list] with [row] back at [index], where a failed delete took it
// from, unless a refetch has already put it back.
export function putBack<T extends { id: string }>(list: T[], row: T, index: number): T[] {
  if (list.some((item) => item.id === row.id)) return list;
  const next = [...list];
  next.splice(Math.min(index, next.length), 0, row);
  return next;
}

// Returns [list] with the row of [row]'s id as [row] again, where a failed
// edit changed it. A row deleted meanwhile stays deleted.
export function putBackRow<T extends { id: string }>(list: T[], row: T): T[] {
  return list.map((item) => (item.id === row.id ? row : item));
}
