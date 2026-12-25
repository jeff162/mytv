/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useCallback, useEffect, useRef, useState } from "react";
import { api } from "./api";
import { isNewerVersion, type ReleaseStatus } from "./releaseCheck";

const DISMISSED_KEY = "mytv_dismissed_release";

export interface ReleaseCheck {
  // Null until the server has answered.
  status: ReleaseStatus | null;
  // The newest release, while it is newer than what the server runs.
  available: string | null;
  showBanner: boolean;
  dismissBanner: () => void;
  refresh: () => Promise<void>;
  // These throw when the server can't be reached.
  setEnabled: (enabled: boolean) => Promise<void>;
  checkNow: () => Promise<void>;
}

// What the server knows about new MyTV releases (server/releaseCheck.ts), for the banner and About.
// - The server does the looking. The page asks it when it opens, when it comes back to the front,
//   and when About opens.
// - An answer older than the latest request is dropped, so a slow read can't undo a change just made.
// - The banner is dismissed per release, in this browser. About goes on showing the release.
export function useReleaseCheck(): ReleaseCheck {
  const [status, setStatus] = useState<ReleaseStatus | null>(null);
  const [dismissed, setDismissed] = useState(() => localStorage.getItem(DISMISSED_KEY));
  const latestRequest = useRef(0);

  const take = useCallback(async (request: () => Promise<ReleaseStatus>) => {
    const id = ++latestRequest.current;
    const answer = await request();
    if (id === latestRequest.current) setStatus(answer);
  }, []);

  const refresh = useCallback(async () => {
    try {
      await take(() => api.getReleaseStatus());
    } catch {
      // Offline, what was last known stays; the offline bar says the rest.
    }
  }, [take]);

  useEffect(() => {
    void refresh();
    const onVisible = () => {
      if (document.visibilityState === "visible") void refresh();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => document.removeEventListener("visibilitychange", onVisible);
  }, [refresh]);

  const available =
    status && isNewerVersion(status.latestVersion, status.serverVersion)
      ? status.latestVersion
      : null;

  return {
    status,
    available,
    showBanner: status?.enabled === true && available !== null && available !== dismissed,
    dismissBanner: () => {
      if (!available) return;
      localStorage.setItem(DISMISSED_KEY, available);
      setDismissed(available);
    },
    refresh,
    setEnabled: (enabled) => take(() => api.setReleaseCheckEnabled(enabled)),
    checkNow: () => take(() => api.checkForRelease()),
  };
}
