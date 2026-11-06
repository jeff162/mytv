/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useSyncExternalStore } from "react";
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
