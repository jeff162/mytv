/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useState } from "react";
import { parseSort, SORT_CHOICES, type ListSort, type SortList } from "./listControls";

const storageKey = (list: SortList) => `mytv_sort_${list}`;

function readSort(list: SortList): ListSort {
  try {
    return parseSort(list, localStorage.getItem(storageKey(list)));
  } catch {
    return SORT_CHOICES[list][0];
  }
}

// Each list's sort, remembered in this browser.
export function useListSort(list: SortList) {
  const [sorts, setSorts] = useState<Partial<Record<SortList, ListSort>>>({});
  const setSort = (sort: ListSort) => {
    setSorts((prev) => ({ ...prev, [list]: sort }));
    try {
      localStorage.setItem(storageKey(list), sort);
    } catch {
      // Remembering the sort is a convenience; it still changes.
    }
  };
  return { sort: sorts[list] ?? readSort(list), setSort };
}
