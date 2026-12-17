/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Trash2 } from "lucide-react";
import { cn } from "../lib/utils";
import { useTapTwice } from "../lib/useTapTwice";

// The small trash button for deleting in place: the first tap turns it red
// with "Confirm", and a second tap within three seconds deletes. Used on
// recommendation cards and Friend Network rows, as Flutter's
// `TapTwiceDeleteButton` is; the Library card's full-height delete rail is
// a different shape and uses `useTapTwice` directly.
export default function TapTwiceDeleteButton({
  title,
  onDelete,
  padding = "p-1.5",
}: {
  title: string;
  onDelete: () => void;
  padding?: "p-1.5" | "p-2";
}) {
  const { armed, tap } = useTapTwice();
  return (
    <button
      type="button"
      title={armed ? "Tap again to delete" : title}
      onClick={(e) => {
        // The recommendation card opens its details on a click.
        e.stopPropagation();
        if (tap()) onDelete();
      }}
      className={cn(
        "flex items-center justify-center rounded-lg transition-all duration-300",
        armed
          ? "bg-red-600 text-white min-w-[60px] flex-col py-1"
          : `${padding} text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/30`,
      )}
    >
      <Trash2 size={armed ? 16 : 14} />
      {armed && <span className="text-[7px] font-black uppercase mt-0.5">Confirm</span>}
    </button>
  );
}
