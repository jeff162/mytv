/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useCallback, useEffect, useMemo, useState } from "react";
import { useAuth } from "./AuthContext";
import { useRecs } from "./RecsContext";
import {
  EMPTY_PAGE_FILTER,
  effectivePageFilter,
  isPageFilterOn,
  pageFilterGroups,
  parsePageFilter,
  type FilterPage,
  type PageFilter,
} from "./pageFilter";

// The page filter is a view preference: kept per profile in this browser,
// remembered across visits, and not synced (_Page filter_ in docs/architecture.md).
// One setting serves every page, each reading the groups it applies to.
function storageKey(profileId: string) {
  return `mytv_page_filter_${profileId}`;
}

function readFilter(profileId: string | undefined): PageFilter {
  return profileId
    ? parsePageFilter(localStorage.getItem(storageKey(profileId)))
    : EMPTY_PAGE_FILTER;
}

export function usePageFilter(page: FilterPage) {
  const { activeProfile } = useAuth();
  const { recommenders } = useRecs();
  const profileId = activeProfile?.id;
  const [filter, setFilterState] = useState<PageFilter>(() => readFilter(profileId));

  useEffect(() => {
    setFilterState(readFilter(profileId));
  }, [profileId]);

  const setFilter = useCallback(
    (next: PageFilter) => {
      setFilterState(next);
      if (profileId) localStorage.setItem(storageKey(profileId), JSON.stringify(next));
    },
    [profileId],
  );

  // Clears the groups this page reads; the others keep their setting for
  // the pages that read them.
  const clear = useCallback(() => {
    const groups = pageFilterGroups(page);
    setFilter({
      recommendedBy: [],
      ratings: groups.rating ? [] : filter.ratings,
      suggestToOthers: groups.suggestToOthers ? false : filter.suggestToOthers,
    });
  }, [filter, page, setFilter]);

  const isOn = useMemo(
    () => isPageFilterOn(effectivePageFilter(filter, page, recommenders)),
    [filter, page, recommenders],
  );

  return { filter, setFilter, clear, isOn, recommenders };
}
