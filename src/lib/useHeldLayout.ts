/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useRef } from "react";
import { holdLayout, type ListLayout } from "./heldLayout";

// Holds `live` for the visit (see heldLayout.ts). A visit starts when the
// component mounts (App remounts the page on a tab switch and on pull to
// refresh), when `viewKey` changes (another filter or tab within the page),
// and when the library reloads (`ready` false, as on a profile switch).
//
// The held layout is kept in a ref written during render, which React
// otherwise advises against. It is safe here because holdLayout is
// idempotent: a render repeated or thrown away holds the same layout.
export function useHeldLayout(
  live: ListLayout,
  present: ReadonlySet<string>,
  viewKey: string,
  ready: boolean,
): ListLayout {
  const held = useRef<{ viewKey: string; layout: ListLayout } | null>(null);
  if (!ready) {
    held.current = null;
    return live;
  }
  const previous = held.current?.viewKey === viewKey ? held.current.layout : null;
  const layout = holdLayout(previous, live, present);
  held.current = { viewKey, layout };
  return layout;
}
