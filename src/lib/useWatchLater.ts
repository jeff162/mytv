/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useCallback } from "react";
import { useLibrary, type AnnotatedShow } from "./LibraryContext";
import { useToast } from "./ToastContext";

// Puts a show in Want to Watch without archiving it, keeping the position,
// with an undo.
export function useWatchLater() {
  const { updateShow } = useLibrary();
  const toast = useToast();
  return useCallback(
    (show: AnnotatedShow) => {
      const before = show.status;
      void updateShow(show.id, { status: "want-to-watch" });
      toast.undo(`Watch later: ${show.title}`, () => {
        void updateShow(show.id, { status: before });
      });
    },
    [updateShow, toast],
  );
}
