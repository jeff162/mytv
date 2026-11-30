/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Held list layout ---
// Watch Now and Library hold a list's layout for the whole visit, so a card
// the user acts on stays where it is and can be clicked again. The rules
// that place a title (watchNowSections, libraryGroups, movieAvailability)
// decide the layout when a visit starts; holdLayout carries it through every
// change after that, until the page is opened again. The Flutter client
// mirrors this in `held_layout.dart`, and `test/fixtures/held-layout.json`
// holds both to the same result, so change them together.
// - A held title keeps its section and position even when the rules would
//   now put it elsewhere or nowhere; its card shows its current state.
// - A title no longer in the profile (deleted) drops out.
// - A title the layout has never held (added, synced in, or newly listed by
//   the rules) goes into the section the rules give it, just after the held
//   title that comes before it there in the rules' order, or first when none
//   does, so a title new at the top of the rules' order is first and nothing
//   already listed moves past another.
// - Sections keep their held order and a new section is placed the same way.
//   A section with nothing left in it is dropped.

export type ListLayout = Array<{ key: string; ids: string[] }>;

// `held` in its own order, with each item of `live` that `isNew` accepts
// placed just after the last held item before it in `live`, or first.
// Items of `live` that are neither new nor held are left out.
function placeNew(held: string[], live: string[], isNew: (item: string) => boolean): string[] {
  const heldSet = new Set(held);
  const first: string[] = [];
  const after = new Map<string, string[]>();
  let anchor: string | null = null;
  for (const item of live) {
    if (isNew(item)) {
      if (anchor === null) first.push(item);
      else after.set(anchor, [...(after.get(anchor) ?? []), item]);
    } else if (heldSet.has(item)) {
      anchor = item;
    }
  }
  return [...first, ...held.flatMap((item) => [item, ...(after.get(item) ?? [])])];
}

// `held` is null when a visit starts, which takes the rules' layout as it is.
// `present` is every title id in the profile, filtered out or not.
export function holdLayout(
  held: ListLayout | null,
  live: ListLayout,
  present: ReadonlySet<string>,
): ListLayout {
  if (!held) {
    return live.filter((section) => section.ids.length > 0).map((s) => ({ ...s, ids: [...s.ids] }));
  }
  const heldIds = new Set(held.flatMap((section) => section.ids));
  const heldKeys = new Set(held.map((section) => section.key));
  const keys = placeNew(
    held.map((section) => section.key),
    live.map((section) => section.key),
    (key) => !heldKeys.has(key),
  );
  return keys
    .map((key) => ({
      key,
      ids: placeNew(
        (held.find((section) => section.key === key)?.ids ?? []).filter((id) => present.has(id)),
        live.find((section) => section.key === key)?.ids ?? [],
        (id) => !heldIds.has(id),
      ),
    }))
    .filter((section) => section.ids.length > 0);
}
