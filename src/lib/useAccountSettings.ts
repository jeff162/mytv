/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Account-scoped settings hook. Reads / writes the key the server tracks
// in `account_settings` (showRecommendations). The first call also
// performs a one-time migration of any pre-existing `mytv_config` value
// out of localStorage and into the server, so users who upgrade past
// this change don't lose their Recommendations toggle preference.
// Household Sources and Search for Matches are each profile's settings
// (`Profile`, src/lib/AuthContext.tsx).

import { useCallback, useEffect, useState } from "react";
import { api } from "./api";
import type { AccountSettings } from "./types";

const DEFAULT_SETTINGS: AccountSettings = {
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

      // Migrate the legacy localStorage `mytv_config` once. Its
      // `enableAI` became each profile's Search for Matches and is not
      // carried over.
      if (localStorage.getItem(MIGRATION_FLAG_KEY)) return;
      const legacy = localStorage.getItem(LEGACY_CONFIG_KEY);
      if (!legacy) {
        localStorage.setItem(MIGRATION_FLAG_KEY, "1");
        return;
      }
      try {
        const parsed = JSON.parse(legacy);
        const updates: Partial<AccountSettings> = {};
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
      setSettings((prev) => ({ ...prev, ...updates }));
      try {
        await api.updateAccountSettings(updates);
        await fetchSettings();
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
