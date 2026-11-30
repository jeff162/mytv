/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The page filter's header button, its sheet, and the empty state a page
// shows while the filter hides everything (_Page filter_ in docs/architecture.md).
// There is no room for active-filter chips under the header, so the
// button's tint and dot and the empty state are what say it is on.

import { useMemo, useState } from "react";
import { AnimatePresence, motion } from "motion/react";
import { Check, ListFilter, User, X } from "lucide-react";
import { cn } from "../lib/utils";
import { ratingLabel } from "../lib/showRating";
import {
  RATING_CHOICES,
  pageFilterGroups,
  recommenderChoices,
  type FilterPage,
  type PageFilter,
  type RatingChoice,
} from "../lib/pageFilter";
import type { usePageFilter } from "../lib/usePageFilter";
import type { MediaType } from "../lib/titleIdentity";
import Portal from "./Portal";

type PageFilterState = ReturnType<typeof usePageFilter>;

const RATING_CHOICE_LABELS: Record<RatingChoice, string> = {
  liked: ratingLabel(3)!,
  ok: ratingLabel(2)!,
  notForMe: ratingLabel(1)!,
  unrated: "Unrated",
};

// The Type group's choices, in order: null is both.
const TYPE_CHOICES: Array<{ value: MediaType | null; label: string }> = [
  { value: null, label: "Both" },
  { value: "tv", label: "TV" },
  { value: "movie", label: "Movies" },
];

function toggled<T>(list: T[], value: T): T[] {
  return list.includes(value) ? list.filter((item) => item !== value) : [...list, value];
}

export function PageFilterButton({ page, state }: { page: FilterPage; state: PageFilterState }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button
        onClick={() => setOpen(true)}
        className={cn(
          "p-1.5 rounded-lg relative shrink-0 transition-colors",
          state.isOn
            ? "bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 hover:bg-indigo-100 dark:hover:bg-indigo-900/50"
            : "bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-400 hover:bg-zinc-200 dark:hover:bg-zinc-700",
        )}
        title={state.isOn ? "Filter (on)" : "Filter"}
        aria-label={state.isOn ? "Filter, on" : "Filter"}
      >
        <ListFilter size={18} />
        {state.isOn && (
          <span className="absolute -top-1 -right-1 w-2.5 h-2.5 bg-indigo-600 rounded-full border-2 border-zinc-50 dark:border-zinc-900" />
        )}
      </button>
      <AnimatePresence>
        {open && (
          <Portal>
            <PageFilterSheet page={page} state={state} onClose={() => setOpen(false)} />
          </Portal>
        )}
      </AnimatePresence>
    </>
  );
}

function Pill({
  selected,
  onClick,
  dashed,
  title,
  children,
}: {
  selected: boolean;
  onClick: () => void;
  dashed?: boolean;
  title?: string;
  children: React.ReactNode;
}) {
  return (
    <button
      onClick={onClick}
      aria-pressed={selected}
      title={title}
      className={cn(
        "inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-sm font-bold transition-all active:scale-95 border",
        selected
          ? "bg-indigo-600 border-indigo-600 text-white shadow-sm"
          : "bg-zinc-100 dark:bg-zinc-800 border-transparent text-zinc-700 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700",
        dashed && !selected && "border-dashed border-zinc-300 dark:border-zinc-600",
      )}
    >
      {children}
    </button>
  );
}

function GroupLabel({ children }: { children: React.ReactNode }) {
  return (
    <h3 className="text-[10px] font-black text-zinc-400 uppercase tracking-widest mb-3">
      {children}
    </h3>
  );
}

function PageFilterSheet({
  page,
  state,
  onClose,
}: {
  page: FilterPage;
  state: PageFilterState;
  onClose: () => void;
}) {
  const { filter, setFilter, clear, isOn, recommenders } = state;
  const groups = pageFilterGroups(page);
  const people = useMemo(() => recommenderChoices(recommenders), [recommenders]);
  const update = (change: Partial<PageFilter>) => setFilter({ ...filter, ...change });

  return (
    <div
      className="fixed inset-0 z-[100] flex items-end sm:items-center justify-center p-4 bg-black/60 backdrop-blur-sm"
      onClick={onClose}
    >
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        onClick={(e) => e.stopPropagation()}
        role="dialog"
        aria-label="Filter"
        className="w-full max-w-lg bg-white dark:bg-zinc-900 rounded-t-3xl sm:rounded-3xl shadow-2xl border border-zinc-200 dark:border-zinc-800 max-h-[85vh] flex flex-col overflow-hidden"
      >
        <header className="flex justify-between items-center p-5 pb-4 shrink-0">
          <div className="min-w-0">
            <h2 className="text-xl font-black text-zinc-900 dark:text-zinc-100 uppercase tracking-widest leading-none">
              Filter
            </h2>
            <p className="text-[10px] text-zinc-500 font-bold uppercase tracking-tighter mt-1">
              Show only what matches
            </p>
          </div>
          <button
            onClick={onClose}
            className="p-2 hover:bg-zinc-100 dark:hover:bg-zinc-800 rounded-full transition-colors"
            aria-label="Close"
          >
            <X size={20} className="text-zinc-400" />
          </button>
        </header>

        <div className="flex-1 overflow-y-auto min-h-0 px-5 space-y-6">
          {groups.mediaType && (
            <section>
              <GroupLabel>Type</GroupLabel>
              {/* One choice, unlike the other groups: picking TV and Movies
                  would mean both, which is no filter. */}
              <div
                role="radiogroup"
                aria-label="Type"
                className="flex gap-2 p-1 bg-zinc-100 dark:bg-zinc-800 rounded-xl"
              >
                {TYPE_CHOICES.map((choice) => (
                  <button
                    key={choice.label}
                    type="button"
                    role="radio"
                    aria-checked={filter.mediaType === choice.value}
                    onClick={() => update({ mediaType: choice.value })}
                    className={cn(
                      "flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all",
                      filter.mediaType === choice.value
                        ? "bg-white dark:bg-zinc-700 shadow-sm text-indigo-600"
                        : "text-zinc-500",
                    )}
                  >
                    {choice.label}
                  </button>
                ))}
              </div>
            </section>
          )}

          <section>
            <GroupLabel>Recommended by</GroupLabel>
            {people.length === 0 ? (
              <p className="text-xs text-zinc-500 dark:text-zinc-400">
                No one has recommended anything yet.
              </p>
            ) : (
              <div className="flex flex-wrap gap-2">
                {people.map((person) => {
                  const selected = filter.recommendedBy.includes(person.key);
                  return (
                    <Pill
                      key={person.key}
                      selected={selected}
                      dashed={!person.isFriend}
                      title={person.isFriend ? undefined : "Not in your friends"}
                      onClick={() =>
                        update({ recommendedBy: toggled(filter.recommendedBy, person.key) })
                      }
                    >
                      {selected ? <Check size={12} /> : person.isFriend && <User size={12} />}
                      {person.name}
                    </Pill>
                  );
                })}
              </div>
            )}
          </section>

          {groups.rating && (
            <section>
              <GroupLabel>Rating</GroupLabel>
              <div className="flex flex-wrap gap-2">
                {RATING_CHOICES.map((choice) => {
                  const selected = filter.ratings.includes(choice);
                  return (
                    <Pill
                      key={choice}
                      selected={selected}
                      onClick={() => update({ ratings: toggled(filter.ratings, choice) })}
                    >
                      {selected && <Check size={12} />}
                      {RATING_CHOICE_LABELS[choice]}
                    </Pill>
                  );
                })}
              </div>
            </section>
          )}

          {groups.suggestToOthers && (
            <section>
              <button
                type="button"
                role="switch"
                aria-checked={filter.suggestToOthers}
                onClick={() => update({ suggestToOthers: !filter.suggestToOthers })}
                className="w-full flex items-center justify-between gap-4 text-left"
              >
                <span className="text-sm font-bold text-zinc-900 dark:text-zinc-100">
                  Suggest to others
                </span>
                <span
                  className={cn(
                    "w-11 h-6 shrink-0 rounded-full transition-all relative flex items-center px-0.5 border-2",
                    filter.suggestToOthers
                      ? "bg-indigo-600 border-indigo-600"
                      : "bg-zinc-100 dark:bg-zinc-800 border-zinc-200 dark:border-zinc-700",
                  )}
                >
                  <motion.span
                    animate={{ x: filter.suggestToOthers ? 20 : 0 }}
                    className="w-4 h-4 bg-white rounded-full shadow-sm"
                  />
                </span>
              </button>
            </section>
          )}
        </div>

        <footer className="flex gap-3 p-5 pt-6 shrink-0">
          <button
            onClick={clear}
            disabled={!isOn}
            className="flex-1 py-3 rounded-2xl text-sm font-bold bg-zinc-100 dark:bg-zinc-800 text-zinc-700 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors disabled:opacity-50 disabled:hover:bg-zinc-100 dark:disabled:hover:bg-zinc-800"
          >
            Clear
          </button>
          <button
            onClick={onClose}
            className="flex-1 py-3 rounded-2xl text-sm font-bold bg-zinc-900 dark:bg-zinc-100 text-white dark:text-zinc-900 hover:bg-zinc-800 dark:hover:bg-white transition-colors"
          >
            Done
          </button>
        </footer>
      </motion.div>
    </div>
  );
}

/** In place of a page's empty copy while the filter hides everything. */
export function FilterEmptyState({ onClear }: { onClear: () => void }) {
  return (
    <div className="text-center py-16 px-6">
      <div className="w-16 h-16 bg-zinc-50 dark:bg-zinc-800 rounded-3xl flex items-center justify-center mx-auto mb-4 border border-zinc-100 dark:border-zinc-700">
        <ListFilter className="text-zinc-300" size={32} />
      </div>
      <p className="text-zinc-400 text-sm italic mb-4">Nothing matches your filter.</p>
      <button
        onClick={onClear}
        className="px-4 py-2 rounded-xl text-xs font-bold bg-indigo-600 text-white hover:bg-indigo-700 transition-colors active:scale-95"
      >
        Clear Filter
      </button>
    </div>
  );
}
