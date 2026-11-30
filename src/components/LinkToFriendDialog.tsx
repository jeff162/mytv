/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Offered when a friend is added whose name is already a recommender on
// other shows as text: the user ticks the ones that mean this friend. Two
// friends can share a first name, so nothing is linked without asking,
// but the usual answer is all of them, so every show starts ticked.
// Flutter's `LinkToFriendDialog` is the same.

import { useMemo, useState } from "react";
import { Check, Link2 } from "lucide-react";
import { motion } from "motion/react";
import Portal from "./Portal";
import { useLibrary } from "../lib/LibraryContext";
import { useRecs } from "../lib/RecsContext";
import { cn } from "../lib/utils";
import type { RecommenderRow } from "../lib/recommenders";
import type { Contact } from "../lib/types";

/**
 * The text rows named [name], ignoring case and surrounding spaces, other
 * than [exclude]'s, whose parent this page has.
 */
export function textRecommendersNamed(
  rows: RecommenderRow[],
  name: string,
  exclude?: { kind: string; id: string },
): RecommenderRow[] {
  const key = name.trim().toLowerCase();
  return rows.filter(
    (row) =>
      row.contactId === null &&
      row.name.trim().toLowerCase() === key &&
      !(exclude && row.parentKind === exclude.kind && row.parentId === exclude.id),
  );
}

export default function LinkToFriendDialog({
  friend,
  rows,
  onClose,
}: {
  friend: Contact;
  rows: RecommenderRow[];
  onClose: () => void;
}) {
  const { shows } = useLibrary();
  const { recs, relinkRecommenders } = useRecs();
  const [ticked, setTicked] = useState<Set<string>>(() => new Set(rows.map((row) => row.id)));
  const [saving, setSaving] = useState(false);

  const titled = useMemo(
    () =>
      rows
        .map((row) => ({
          row,
          title:
            row.parentKind === "show"
              ? shows.find((show) => show.id === row.parentId)?.title
              : recs.find((rec) => rec.id === row.parentId)?.title,
        }))
        .filter((item): item is { row: RecommenderRow; title: string } => !!item.title)
        .sort((a, b) => a.title.localeCompare(b.title)),
    [rows, shows, recs],
  );
  const allTicked = titled.every(({ row }) => ticked.has(row.id));

  const toggle = (id: string) =>
    setTicked((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const link = async () => {
    setSaving(true);
    try {
      const ids = titled.map(({ row }) => row.id).filter((id) => ticked.has(id));
      if (ids.length > 0) await relinkRecommenders(ids, friend.id);
      onClose();
    } finally {
      setSaving(false);
    }
  };

  if (titled.length === 0) return null;
  return (
    <Portal>
      <motion.div
        initial={{ opacity: 0 }}
        animate={{ opacity: 1 }}
        className="fixed inset-0 z-[110] flex items-end sm:items-center justify-center p-4 pb-24 sm:pb-4 bg-zinc-900/40 backdrop-blur-sm"
      >
        <div
          role="dialog"
          aria-labelledby="link-to-friend-title"
          className="bg-white dark:bg-zinc-900 w-full max-w-sm rounded-3xl p-6 shadow-2xl"
        >
          <h2
            id="link-to-friend-title"
            className="text-lg font-bold text-zinc-900 dark:text-zinc-100 flex items-center gap-2"
          >
            <Link2 size={18} className="text-indigo-600" />
            Is this {friend.name}?
          </h2>
          <p className="text-sm text-zinc-500 mt-1">
            These titles name {friend.name} as a recommender. Tick the ones that mean this friend.
          </p>
          <div className="flex justify-end mt-3">
            <button
              type="button"
              onClick={() =>
                setTicked(allTicked ? new Set() : new Set(titled.map(({ row }) => row.id)))
              }
              className="text-xs font-bold text-indigo-600 dark:text-indigo-400"
            >
              {allTicked ? "Clear all" : "Mark all"}
            </button>
          </div>
          <ul className="mt-2 max-h-64 overflow-y-auto space-y-1">
            {titled.map(({ row, title }) => (
              <li key={row.id}>
                <button
                  type="button"
                  role="checkbox"
                  aria-checked={ticked.has(row.id)}
                  onClick={() => toggle(row.id)}
                  className="w-full flex items-center gap-3 px-3 py-2 rounded-xl hover:bg-zinc-50 dark:hover:bg-zinc-800 text-left"
                >
                  <span
                    className={cn(
                      "w-5 h-5 rounded-md border-2 flex items-center justify-center shrink-0",
                      ticked.has(row.id)
                        ? "bg-indigo-600 border-indigo-600 text-white"
                        : "border-zinc-300 dark:border-zinc-600",
                    )}
                  >
                    {ticked.has(row.id) && <Check size={14} />}
                  </span>
                  <span className="text-sm text-zinc-900 dark:text-zinc-100 truncate">{title}</span>
                  <span className="ml-auto text-[10px] font-bold uppercase text-zinc-400">
                    {row.parentKind === "show" ? "Library" : "Rec"}
                  </span>
                </button>
              </li>
            ))}
          </ul>
          <div className="flex gap-3 mt-5">
            <button
              type="button"
              onClick={onClose}
              className="flex-1 py-3 rounded-2xl font-bold bg-zinc-100 dark:bg-zinc-800 text-zinc-700 dark:text-zinc-200"
            >
              Not now
            </button>
            <button
              type="button"
              onClick={link}
              disabled={saving}
              className="flex-1 py-3 rounded-2xl font-bold bg-indigo-600 text-white disabled:opacity-50"
            >
              Link
            </button>
          </div>
        </div>
      </motion.div>
    </Portal>
  );
}
