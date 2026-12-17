/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import type { ReactNode } from "react";
import { Loader2, WifiOff } from "lucide-react";
import { useServerCheck } from "../lib/useServerReachable";
import { fillMessage, SHARED_MESSAGES } from "../lib/sharedMessages";

// Shows `children` only while the server can be reached, and otherwise a
// note with Retry, so a step that needs the server is not started offline
// and refused at the end. `action` fills the shared `needsServer` message,
// "You need to be connected to MyTV to {action}.". With `active` false it
// shows `children` and checks nothing, for a step past the point that
// needed the server.
export default function NeedsServer({
  action,
  active = true,
  children,
}: {
  action: string;
  active?: boolean;
  children: ReactNode;
}) {
  const { reachable, checking, retry } = useServerCheck(active);
  if (!active || reachable) return <>{children}</>;

  return (
    <div className="flex flex-col items-center gap-3 py-8 px-4 text-center">
      <div className="p-3 rounded-full bg-zinc-100 dark:bg-zinc-800 text-zinc-400">
        <WifiOff size={20} />
      </div>
      <p className="text-sm italic text-zinc-500 dark:text-zinc-400">
        {checking
          ? "Checking the connection…"
          : fillMessage(SHARED_MESSAGES.needsServer, { action })}
      </p>
      <button
        type="button"
        onClick={() => void retry()}
        disabled={checking}
        className="inline-flex items-center gap-2 px-4 py-2 rounded-xl bg-zinc-900 dark:bg-zinc-100 text-white dark:text-zinc-900 text-xs font-bold disabled:opacity-50"
      >
        {checking && <Loader2 size={12} className="animate-spin" />}
        Retry
      </button>
    </div>
  );
}

// An inline note for a form that still partly works offline: says what
// needs the server, with Retry. `check` comes from useServerCheck.
export function OfflineNote({
  check,
  message,
}: {
  check: ReturnType<typeof useServerCheck>;
  message: string;
}) {
  if (check.reachable) return null;
  return (
    <p className="text-xs italic text-indigo-700 dark:text-indigo-300">
      {check.checking ? "Checking the connection…" : message}{" "}
      {!check.checking && (
        <button
          type="button"
          onClick={() => void check.retry()}
          className="font-bold not-italic underline"
        >
          Retry
        </button>
      )}
    </p>
  );
}

// A recommendation code is opened on the server; a friend invite is not, so
// the import forms stay open offline and only refuse codes.
export const IMPORT_OFFLINE_NOTE =
  "You're offline. You can add a friend from an invite; importing recommendations needs a connection to MyTV.";
export const IMPORT_NEEDS_SERVER =
  "Importing recommendations needs a connection to MyTV. Try again when you're connected.";
