/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from "react";
import { api } from "./api";

function subscribe(callback: () => void): () => void {
  window.addEventListener("online", callback);
  window.addEventListener("offline", callback);
  window.addEventListener("server-reachable-status", callback);
  return () => {
    window.removeEventListener("online", callback);
    window.removeEventListener("offline", callback);
    window.removeEventListener("server-reachable-status", callback);
  };
}

// Whether the MyTV server can be reached right now, as the offline banner
// sees it.
export function useServerReachable(): boolean {
  return useSyncExternalStore(
    subscribe,
    () => navigator.onLine && api.isServerReachable(),
    () => true,
  );
}

// For a step that needs the server: checks it when the step becomes
// `active`, because the remembered state can be stale either way, and
// offers `retry`. While remembered as reachable the step shows straight
// away and the check runs behind it.
export function useServerCheck(active = true) {
  const reachable = useServerReachable();
  const [checking, setChecking] = useState(false);
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  const retry = useCallback(async () => {
    setChecking(true);
    await api.recheckServer();
    if (mounted.current) setChecking(false);
  }, []);

  useEffect(() => {
    if (active) void retry();
  }, [active, retry]);

  return { reachable, checking, retry };
}
