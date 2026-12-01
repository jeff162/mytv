/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useLayoutEffect, useRef } from "react";

// Scrolls the page to the top when `listKey`, what the user has chosen to
// list, changes. The scroll position would otherwise be kept, which means
// nothing in the new list and can leave its start under a pinned header.
// The returned ref goes on the page's root, inside the element that scrolls
// (PullToRefresh).
export function useScrollToTop(listKey: string) {
  const root = useRef<HTMLDivElement>(null);
  const shownKey = useRef(listKey);
  useLayoutEffect(() => {
    if (shownKey.current === listKey) return;
    shownKey.current = listKey;
    const list = root.current?.closest(".overflow-y-auto");
    if (list) list.scrollTop = 0;
  }, [listKey]);
  return root;
}
