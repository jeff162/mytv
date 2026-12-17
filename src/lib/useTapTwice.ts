/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useCallback, useEffect, useRef, useState } from "react";

const CONFIRM_WINDOW_MS = 3000;

// The two-tap confirm for an action done in place (ui-patterns.md →
// "Two-tap confirm for destructive actions"): `tap` arms on the first tap
// and answers true on a second one within three seconds, when the caller
// acts. Each tap and unmounting cancel the pending disarm, so a timer left
// from an earlier tap cannot disarm a later one. Flutter's
// `TapTwiceDeleteButton` keeps the same rules.
export function useTapTwice() {
  const [armed, setArmed] = useState(false);
  // Read by `tap`, so a second tap before React re-renders still confirms.
  const armedRef = useRef(false);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);

  const set = useCallback((next: boolean) => {
    clearTimeout(timer.current);
    armedRef.current = next;
    setArmed(next);
    if (next) timer.current = setTimeout(() => set(false), CONFIRM_WINDOW_MS);
  }, []);

  useEffect(() => () => clearTimeout(timer.current), []);

  const tap = useCallback(() => {
    const confirmed = armedRef.current;
    set(!confirmed);
    return confirmed;
  }, [set]);
  const disarm = useCallback(() => set(false), [set]);

  return { armed, tap, disarm };
}
