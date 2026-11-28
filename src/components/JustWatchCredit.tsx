/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { cn } from "../lib/utils";

// TMDB's watch-provider data comes from JustWatch, whose terms ask for this
// credit wherever it is shown. Flutter's `JustWatchCredit` matches it.
export default function JustWatchCredit({ className }: { className?: string }) {
  return (
    <p className={cn("text-[10px] text-zinc-400 font-medium", className)}>
      Where-to-watch data from{" "}
      <a
        href="https://www.justwatch.com/"
        target="_blank"
        rel="noreferrer"
        className="font-bold underline underline-offset-2 hover:text-indigo-500"
      >
        JustWatch
      </a>
    </p>
  );
}
