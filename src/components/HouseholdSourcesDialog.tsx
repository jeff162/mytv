/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The confirmation for turning Household Sources on or off for the active
// profile (ADR-007). Joining switches the profile to the household list, or
// starts that list from its sources when no other profile uses it. Leaving
// either restores the profile's own list from before it joined or adds the
// household's sources to it.

import { useEffect, useState, type ReactNode } from "react";
import { Home, Loader2 } from "lucide-react";
import Dialog from "./Dialog";
import NeedsServer from "./NeedsServer";
import { api } from "../lib/api";
import { useAuth } from "../lib/AuthContext";
import { useToast } from "../lib/ToastContext";
import { useServerReachable } from "../lib/useServerReachable";
import { formatDate } from "../lib/utils";
import type { HouseholdLeave, HouseholdSourcesStatus } from "../lib/types";

function sourceCount(count: number) {
  return count === 1 ? "1 source" : `${count} sources`;
}

// How the profile's list from before it joined compares with the
// household's.
function comparison({ ownSourceCount, ownOnlyCount, householdOnlyCount }: HouseholdSourcesStatus) {
  if (ownSourceCount === 0) return "Your prior list of sources was empty.";
  const extra = `has ${sourceCount(ownOnlyCount)} missing from the household list`;
  if (ownOnlyCount > 0 && householdOnlyCount > 0) {
    return `Your old list ${extra}, and lacks ${householdOnlyCount} that it has.`;
  }
  if (ownOnlyCount > 0) return `Your old list ${extra}.`;
  if (householdOnlyCount > 0) {
    return `Your old list is missing ${sourceCount(householdOnlyCount)} compared to the household list.`;
  }
  return "Your old list has the same sources as the household list.";
}

export default function HouseholdSourcesDialog({ onClose }: { onClose: () => void }) {
  const { activeProfile, setHouseholdSources } = useAuth();
  const toast = useToast();
  const [status, setStatus] = useState<HouseholdSourcesStatus | null>(null);
  const [failed, setFailed] = useState(false);
  const [saving, setSaving] = useState<null | "join" | HouseholdLeave>(null);
  const profileId = activeProfile?.id;
  const reachable = useServerReachable();

  // Loaded once the server can be reached, as after Retry.
  useEffect(() => {
    if (!profileId || !reachable) return;
    let current = true;
    api
      .getHouseholdSources(profileId)
      .then((answer) => current && setStatus(answer))
      .catch(() => current && setFailed(true));
    return () => {
      current = false;
    };
  }, [profileId, reachable]);

  const change = async (useHouseholdSources: boolean, leave?: HouseholdLeave) => {
    if (!profileId) return;
    setSaving(leave ?? "join");
    try {
      await setHouseholdSources(profileId, useHouseholdSources, leave);
      onClose();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Couldn't change Household Sources. Try again.");
      setSaving(null);
    }
  };

  const joining = !activeProfile?.useHouseholdSources;
  const busy = saving !== null;
  const spinner = (which: typeof saving) =>
    saving === which && <Loader2 className="animate-spin" size={16} />;
  const primary =
    "w-full px-4 py-3 rounded-2xl bg-indigo-600 text-white font-bold hover:bg-indigo-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2";
  const secondary =
    "w-full px-4 py-3 rounded-2xl border border-zinc-200 dark:border-zinc-800 text-zinc-600 dark:text-zinc-300 font-bold hover:bg-zinc-50 dark:hover:bg-zinc-900 transition-colors disabled:opacity-50 flex items-center justify-center gap-2";
  const cancel = (
    <button onClick={onClose} disabled={busy} className={secondary}>
      Cancel
    </button>
  );

  let title: string;
  let body: ReactNode = null;
  let buttons: ReactNode = null;
  if (joining) {
    title = !status
      ? "Turn On Household Sources?"
      : status.householdInUse
        ? "Join Household Sources?"
        : "Start Household Sources?";
    if (status) {
      body = status.householdInUse
        ? "You'll use the household list of sources. Your own list is kept in case you turn this off."
        : `Your ${sourceCount(status.ownSourceCount)} become the household list. Other profiles can turn on Household Sources to share it. Your own list is kept in case you turn this off.`;
      buttons = (
        <div className="mt-6 flex gap-2">
          {cancel}
          <button onClick={() => void change(true)} disabled={busy} className={primary}>
            {spinner("join")}
            {status.householdInUse ? "Join" : "Turn On"}
          </button>
        </div>
      );
    }
  } else {
    title = "Stop using Household Sources?";
    if (status) {
      const joined = formatDate(status.householdJoinedAt);
      body = (
        <>
          {joined ? `You joined Household Sources on ${joined}. ` : ""}
          {comparison(status)}
          {!status.householdInUse &&
            " No other profile uses the household list, so it will be deleted."}
        </>
      );
      buttons = (
        <div className="mt-6 flex flex-col gap-2">
          <button onClick={() => void change(false, "restore")} disabled={busy} className={primary}>
            {spinner("restore")}
            {status.ownSourceCount > 0 ? "Restore my old sources" : "Start with no sources"}
          </button>
          <button onClick={() => void change(false, "copy")} disabled={busy} className={secondary}>
            {spinner("copy")}
            {status.ownSourceCount > 0
              ? "Add the household sources to mine"
              : "Copy the household sources"}
          </button>
          {cancel}
        </div>
      );
    }
  }

  return (
    <Dialog
      width="sm"
      labelledBy="household-sources-title"
      onDismiss={() => !busy && onClose()}
      bodyClassName="p-6"
    >
      <div className="w-12 h-12 mx-auto mb-4 bg-indigo-50 dark:bg-indigo-950 text-indigo-600 rounded-2xl flex items-center justify-center">
        <Home size={22} />
      </div>
      <h3
        id="household-sources-title"
        className="text-center text-lg font-black text-zinc-900 dark:text-zinc-100"
      >
        {title}
      </h3>
      <NeedsServer action="change Household Sources">
        {status ? (
          <>
            <p className="text-center text-sm text-zinc-500 dark:text-zinc-400 mt-3 leading-relaxed">
              {body}
            </p>
            {buttons}
          </>
        ) : failed ? (
          <>
            <p className="text-center text-sm text-zinc-500 dark:text-zinc-400 mt-3 leading-relaxed">
              Couldn't load your sources from MyTV. Try again later.
            </p>
            <div className="mt-6 flex gap-2">{cancel}</div>
          </>
        ) : (
          <div className="flex justify-center py-8 text-zinc-400">
            <Loader2 className="animate-spin" size={20} />
          </div>
        )}
      </NeedsServer>
    </Dialog>
  );
}
