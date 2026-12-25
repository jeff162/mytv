/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useEffect, useState } from "react";
import { ExternalLink, Loader2, Sparkles, X } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import type { ReleaseCheck } from "../lib/useReleaseCheck";

const RELEASE_URL = `${__APP_REPO_URL__}/releases/latest`;

export function ReleaseBanner({ check }: { check: ReleaseCheck }) {
  return (
    <AnimatePresence>
      {check.showBanner && (
        <motion.div
          initial={{ height: 0, opacity: 0 }}
          animate={{ height: "auto", opacity: 1 }}
          exit={{ height: 0, opacity: 0 }}
          className="w-full relative bg-indigo-600 text-white z-50 shrink-0 overflow-hidden"
        >
          <a
            href={RELEASE_URL}
            target="_blank"
            rel="noopener noreferrer"
            className="flex items-center justify-center gap-2 px-10 py-1.5 text-xs font-bold hover:bg-indigo-700"
          >
            <Sparkles size={12} />
            MyTV {check.available} is available
          </a>
          <button
            type="button"
            onClick={check.dismissBanner}
            aria-label="Dismiss"
            className="absolute right-0 inset-y-0 w-10 flex items-center justify-center hover:bg-indigo-700"
          >
            <X size={14} />
          </button>
        </motion.div>
      )}
    </AnimatePresence>
  );
}

// The part of About that turns the check on and shows what it found.
export function ReleaseCheckSettings({ check }: { check: ReleaseCheck }) {
  const { status, available, refresh } = check;
  const [busy, setBusy] = useState(false);
  const [unreachable, setUnreachable] = useState(false);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  if (!status) return null;

  const run = async (action: () => Promise<void>) => {
    if (busy) return;
    setBusy(true);
    setUnreachable(false);
    try {
      await action();
    } catch {
      setUnreachable(true);
    } finally {
      setBusy(false);
    }
  };

  // Turning it on looks at once, so the user sees that it works.
  const toggle = () =>
    run(async () => {
      await check.setEnabled(!status.enabled);
      if (!status.enabled) await check.checkNow();
    });

  const error = unreachable
    ? "Couldn't reach the server."
    : status.checkFailed
      ? "Couldn't get the latest release from GitHub."
      : null;

  return (
    <div className="mt-5 rounded-2xl bg-zinc-50 dark:bg-zinc-800/50 p-4 text-left">
      {available && (
        <a
          href={RELEASE_URL}
          target="_blank"
          rel="noopener noreferrer"
          className="mb-3 flex items-center justify-center gap-2 px-4 py-2 rounded-xl bg-indigo-600 hover:bg-indigo-700 text-white text-sm font-bold"
        >
          <ExternalLink size={14} />
          MyTV {available} is available
        </a>
      )}
      <div className="flex items-center justify-between gap-3">
        <span id="release-check-label" className="text-sm font-semibold">
          Check for New Releases
        </span>
        <button
          type="button"
          role="switch"
          aria-checked={status.enabled}
          aria-labelledby="release-check-label"
          onClick={toggle}
          disabled={busy}
          className={`w-12 h-6 shrink-0 rounded-full transition-colors relative ${status.enabled ? "bg-indigo-600" : "bg-zinc-200 dark:bg-zinc-700"}`}
        >
          <div
            className={`absolute top-1 w-4 h-4 bg-white rounded-full transition-transform ${status.enabled ? "left-7" : "left-1"}`}
          />
        </button>
      </div>
      <p className="mt-1 text-[11px] text-zinc-500 dark:text-zinc-400 leading-relaxed">
        Asks GitHub about once a week, for everyone on this server. GitHub sees your internet
        address, but nothing about your shows.
      </p>
      <div className="mt-2 flex items-center justify-between gap-3 text-[11px] text-zinc-500 dark:text-zinc-400">
        <span>
          {status.checkedAt === null
            ? "Not checked yet"
            : `Last checked ${new Date(status.checkedAt).toLocaleDateString(undefined, { dateStyle: "medium" })}`}
          {status.checkedAt !== null && !available && " · Up to date"}
        </span>
        <button
          type="button"
          onClick={() => run(check.checkNow)}
          disabled={busy}
          className="shrink-0 flex items-center gap-1 font-bold text-indigo-600 dark:text-indigo-400 hover:underline disabled:cursor-wait"
        >
          {busy && <Loader2 size={12} className="animate-spin" />}
          Check Now
        </button>
      </div>
      {error && (
        <p role="alert" className="mt-2 text-[11px] text-red-600 dark:text-red-400">
          {error}
        </p>
      )}
    </div>
  );
}
