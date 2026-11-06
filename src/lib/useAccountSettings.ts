/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Account-scoped settings hook. Reads / writes the same three keys
// the server tracks in `account_settings` (householdSources,
// enableAI, showRecommendations). The first call also performs a
// one-time migration of any pre-existing `mytv_config` value out of
// localStorage and into the server, so users who upgrade past this
// change don't lose their AI / Recommendations toggle preferences.
//
// Flipping `householdSources` is intentionally not optimistic: the
// server runs a transaction that promotes (or demotes) source rows
// across profiles, and the client needs the post-flip sources list
// before it can render correctly. The hook re-fetches and dispatches
// `mytv-force-refresh-data` so LibraryContext re-pulls the sources
// + shows view.

import { useCallback, useEffect, useState } from "react";
import { api } from "./api";
import type { AccountSettings } from "./types";

const DEFAULT_SETTINGS: AccountSettings = {
  householdSources: false,
  enableAI: true,
  showRecommendations: true,
};

const LEGACY_CONFIG_KEY = "mytv_config";
const MIGRATION_FLAG_KEY = "mytv_config_migrated";

export function useAccountSettings() {
  const [settings, setSettings] = useState<AccountSettings>(DEFAULT_SETTINGS);
  const [loading, setLoading] = useState(true);

  const fetchSettings = useCallback(async () => {
    try {
      const result = await api.getAccountSettings();
      setSettings(result);
    } catch (e) {
      console.warn("Failed to fetch account settings", e);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      await fetchSettings();
      if (cancelled) return;

      // Migrate the legacy localStorage `mytv_config` once. Only the
      // two preference toggles ever lived there; householdSources is
      // brand-new and starts at the server default.
      if (localStorage.getItem(MIGRATION_FLAG_KEY)) return;
      const legacy = localStorage.getItem(LEGACY_CONFIG_KEY);
      if (!legacy) {
        localStorage.setItem(MIGRATION_FLAG_KEY, "1");
        return;
      }
      try {
        const parsed = JSON.parse(legacy);
        const updates: Partial<AccountSettings> = {};
        if (typeof parsed.enableAI === "boolean") updates.enableAI = parsed.enableAI;
        if (typeof parsed.showRecommendations === "boolean")
          updates.showRecommendations = parsed.showRecommendations;
        if (Object.keys(updates).length > 0) {
          await api.updateAccountSettings(updates);
          if (!cancelled) await fetchSettings();
        }
        localStorage.setItem(MIGRATION_FLAG_KEY, "1");
        localStorage.removeItem(LEGACY_CONFIG_KEY);
      } catch (e) {
        console.warn("Failed to migrate legacy mytv_config", e);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [fetchSettings]);

  const update = useCallback(
    async (updates: Partial<AccountSettings>) => {
      const previous = settings;
      // Optimistic for the no-side-effect toggles only.
      const isHouseholdFlip =
        "householdSources" in updates && updates.householdSources !== previous.householdSources;
      if (!isHouseholdFlip) {
        setSettings((prev) => ({ ...prev, ...updates }));
      }
      try {
        await api.updateAccountSettings(updates);
        await fetchSettings();
        if (isHouseholdFlip) {
          // The source list belongs to a different scope now.
          // LibraryContext owns this event listener.
          window.dispatchEvent(new CustomEvent("mytv-force-refresh-data"));
        }
      } catch (e) {
        console.error("Failed to update account settings", e);
        setSettings(previous);
        throw e;
      }
    },
    [settings, fetchSettings],
  );

  return { settings, loading, update, refetch: fetchSettings };
}
