/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The search box and sort under a page's header, the letter strip, and the
// empty state of a search (_Search and sort_ in docs/ui-patterns.md).

import type { PointerEvent } from "react";
import { ArrowUpDown, Search, X } from "lucide-react";
import {
  letterTargets,
  SORT_CHOICES,
  sortLabel,
  type ListSort,
  type SortList,
} from "../lib/listControls";
import { cn } from "../lib/utils";
import Portal from "./Portal";

export function ListControls({
  search,
  onSearch,
  sort,
  className,
}: {
  search: string;
  onSearch: (search: string) => void;
  // Left out where the list has one order.
  sort?: { list: SortList; value: ListSort; onChange: (sort: ListSort) => void };
  className?: string;
}) {
  return (
    <div className={cn("flex items-center gap-2", className)}>
      <div className="relative flex-1 min-w-0">
        <Search
          size={14}
          className="absolute left-3 top-1/2 -translate-y-1/2 text-zinc-400 pointer-events-none"
        />
        {/* 16px text on a phone, below which iOS zooms the page on focus. */}
        <input
          type="text"
          inputMode="search"
          enterKeyHint="search"
          value={search}
          onChange={(e) => onSearch(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter") e.currentTarget.blur();
            else if (e.key === "Escape") onSearch("");
          }}
          placeholder="Search"
          aria-label="Search titles"
          className="w-full pl-8 pr-8 py-1.5 rounded-xl text-base sm:text-sm bg-zinc-100 dark:bg-zinc-800 text-zinc-900 dark:text-zinc-100 placeholder:text-zinc-400 outline-none focus:ring-2 focus:ring-indigo-500"
        />
        {search && (
          <button
            onClick={() => onSearch("")}
            className="absolute right-1.5 top-1/2 -translate-y-1/2 p-1 text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200"
            aria-label="Clear search"
          >
            <X size={14} />
          </button>
        )}
      </div>
      {sort && (
        <div className="relative shrink-0">
          <ArrowUpDown
            size={12}
            className="absolute left-2.5 top-1/2 -translate-y-1/2 text-zinc-400 pointer-events-none"
          />
          <select
            value={sort.value}
            onChange={(e) => sort.onChange(e.target.value as ListSort)}
            aria-label="Sort by"
            className="appearance-none pl-7 pr-3 py-2 rounded-xl text-xs font-bold bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 outline-none focus:ring-2 focus:ring-indigo-500 cursor-pointer"
          >
            {SORT_CHOICES[sort.list].map((choice) => (
              <option key={choice} value={choice}>
                {sortLabel(choice, sort.list)}
              </option>
            ))}
          </select>
        </div>
      )}
    </div>
  );
}

export function SearchEmptyState({ onClearFilter }: { onClearFilter?: () => void }) {
  return (
    <div className="text-center py-16 px-6">
      <p className="text-zinc-400 text-sm italic mb-4">
        {onClearFilter ? "No titles match your search and filter." : "No titles match your search."}
      </p>
      {onClearFilter && (
        <button
          onClick={onClearFilter}
          className="px-4 py-2 rounded-xl text-xs font-bold bg-indigo-600 text-white hover:bg-indigo-700 transition-colors active:scale-95"
        >
          Clear Filter
        </button>
      )}
    </div>
  );
}

// Jumps to the first title of a letter, tapped or dragged over. A card is
// found by its data-title-id and stops below the page's pinned header by its
// own scroll margin. Drawn in a portal, so a drag on it is not taken for a
// pull to refresh or a page swipe (PullToRefresh).
export function LetterStrip({ titles }: { titles: Array<{ id: string; title: string }> }) {
  const targets = letterTargets(titles);
  if (targets.length < 2) return null;

  const jump = (id: string | undefined) => {
    if (!id) return;
    const card = document.querySelector<HTMLElement>(`[data-title-id="${CSS.escape(id)}"]`);
    const list = card?.closest<HTMLElement>(".overflow-y-auto");
    if (!card || !list) return;
    // Laid-out offsets rather than scrollIntoView, which goes to where a card
    // is drawn: after a change of sort, cards are still sliding into place.
    let top = -parseFloat(getComputedStyle(card).scrollMarginTop);
    for (
      let element: HTMLElement | null = card;
      element && element !== list;
      element = element.offsetParent as HTMLElement | null
    ) {
      top += element.offsetTop;
    }
    list.scrollTop = top;
  };
  const jumpToPointer = (e: PointerEvent<HTMLElement>) => {
    const { top, height } = e.currentTarget.getBoundingClientRect();
    const index = Math.floor(((e.clientY - top) / height) * targets.length);
    jump(targets[Math.min(Math.max(index, 0), targets.length - 1)].id);
  };

  return (
    <Portal>
      <nav
        aria-label="Jump to letter"
        onPointerDown={(e) => {
          e.currentTarget.setPointerCapture(e.pointerId);
          jumpToPointer(e);
        }}
        onPointerMove={(e) => {
          if (e.currentTarget.hasPointerCapture(e.pointerId)) jumpToPointer(e);
        }}
        // The right edge of the app's column, which is 32rem at most.
        style={{
          right: "max(0px, calc(50vw - 16rem))",
          height: `min(60vh, ${targets.length * 16}px)`,
        }}
        className="fixed top-1/2 -translate-y-1/2 z-30 w-4 flex flex-col touch-none select-none cursor-pointer"
      >
        {targets.map(({ letter, id }) => (
          <button
            key={letter}
            // Pointers are handled by the strip; this is for the keyboard.
            onClick={(e) => e.detail === 0 && jump(id)}
            className="flex-1 min-h-0 flex items-center justify-center text-[9px] leading-none font-black text-indigo-600 dark:text-indigo-400"
          >
            {letter}
          </button>
        ))}
      </nav>
    </Portal>
  );
}
