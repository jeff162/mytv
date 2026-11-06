/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Lightweight toast system. Replaces the ~25 `alert()` call sites
// scattered across components — most of them surfacing operation
// failures or completion messages — with a non-blocking, animated
// banner.
//
// Three intent-flavoured helpers plus an undo variant:
//   toast.error(msg)        — red, for failures and validation rejections
//   toast.success(msg)      — green, for completed operations
//   toast.info(msg)         — indigo, for advisory / "we queued this" notes
//   toast.undo(msg, onUndo) — indigo, with an "Undo" action button
//
// Each toast auto-dismisses after `DURATION_MS` (or `UNDO_DURATION_MS`
// for the undo variant — those need a beat longer to read and decide).
// Multiple toasts stack vertically; pressing the X dismisses any of
// them early. Pressing Undo on one of several stacked undo toasts
// extends the remaining undo toasts' timers back to full duration —
// when a user is in "wait, undo that" mode they often have more than
// one click to walk back, and we don't want toasts disappearing
// mid-scan.
//
// Confirmations (yes/no) still use `window.confirm` — those need a
// blocking decision, which a toast can't provide. The 6 confirm()
// call sites are left alone.

import React, { createContext, useCallback, useContext, useRef, useState } from "react";
import { motion, AnimatePresence } from "motion/react";
import { X, CheckCircle2, AlertCircle, Info, Undo2 } from "lucide-react";
import Portal from "../components/Portal";
import { cn } from "./utils";

const DURATION_MS = 3000;
const UNDO_DURATION_MS = 5000;

export type ToastVariant = "error" | "success" | "info";

interface ToastItem {
  id: number;
  message: string;
  variant: ToastVariant;
  onUndo?: () => void;
}

interface ToastContextType {
  show: (message: string, variant?: ToastVariant) => void;
  error: (message: string) => void;
  success: (message: string) => void;
  info: (message: string) => void;
  undo: (message: string, onUndo: () => void) => void;
}

const ToastContext = createContext<ToastContextType | undefined>(undefined);

let nextId = 1;

const variantStyles: Record<
  ToastVariant,
  { bg: string; iconColor: string; Icon: typeof CheckCircle2 }
> = {
  error: { bg: "bg-red-600", iconColor: "text-white", Icon: AlertCircle },
  success: { bg: "bg-green-600", iconColor: "text-white", Icon: CheckCircle2 },
  info: { bg: "bg-indigo-600", iconColor: "text-white", Icon: Info },
};

export function ToastProvider({ children }: { children: React.ReactNode }) {
  const [toasts, setToasts] = useState<ToastItem[]>([]);
  // Per-id dismiss timers, kept in a ref so resetting them doesn't
  // trigger renders or risk stale closures over `toasts`.
  const timersRef = useRef<Map<number, ReturnType<typeof setTimeout>>>(new Map());

  const scheduleDismiss = useCallback((id: number, ms: number) => {
    const existing = timersRef.current.get(id);
    if (existing) clearTimeout(existing);
    timersRef.current.set(
      id,
      setTimeout(() => {
        timersRef.current.delete(id);
        setToasts((prev) => prev.filter((t) => t.id !== id));
      }, ms),
    );
  }, []);

  const dismiss = useCallback((id: number) => {
    const existing = timersRef.current.get(id);
    if (existing) {
      clearTimeout(existing);
      timersRef.current.delete(id);
    }
    setToasts((prev) => prev.filter((t) => t.id !== id));
  }, []);

  const show = useCallback(
    (message: string, variant: ToastVariant = "info") => {
      const id = nextId++;
      setToasts((prev) => [...prev, { id, message, variant }]);
      scheduleDismiss(id, DURATION_MS);
    },
    [scheduleDismiss],
  );

  const undo = useCallback(
    (message: string, onUndo: () => void) => {
      const id = nextId++;
      setToasts((prev) => [...prev, { id, message, variant: "info", onUndo }]);
      scheduleDismiss(id, UNDO_DURATION_MS);
    },
    [scheduleDismiss],
  );

  const handleUndoClick = useCallback(
    (id: number, cb: () => void) => {
      cb();
      const existing = timersRef.current.get(id);
      if (existing) {
        clearTimeout(existing);
        timersRef.current.delete(id);
      }
      setToasts((prev) => {
        const next = prev.filter((t) => t.id !== id);
        // Extend any remaining undo toasts so the user has time to
        // walk back the rest of their mistakes.
        for (const t of next) {
          if (t.onUndo) scheduleDismiss(t.id, UNDO_DURATION_MS);
        }
        return next;
      });
    },
    [scheduleDismiss],
  );

  const value: ToastContextType = {
    show,
    error: (msg) => show(msg, "error"),
    success: (msg) => show(msg, "success"),
    info: (msg) => show(msg, "info"),
    undo,
  };

  return (
    <ToastContext.Provider value={value}>
      {children}
      <Portal>
        <div className="fixed top-0 left-1/2 -translate-x-1/2 z-[200] w-[90%] max-w-sm flex flex-col gap-2 pt-4 pointer-events-none">
          <AnimatePresence>
            {toasts.map((t) => {
              const { bg, iconColor, Icon } = variantStyles[t.variant];
              return (
                <motion.div
                  key={t.id}
                  initial={{ y: -50, opacity: 0 }}
                  animate={{ y: 0, opacity: 1 }}
                  exit={{ y: -20, opacity: 0 }}
                  className={cn(
                    "text-white px-4 py-3 rounded-2xl shadow-xl flex items-start gap-3 pointer-events-auto",
                    bg,
                  )}
                >
                  <div className="bg-white/20 p-1.5 rounded-full shrink-0">
                    <Icon size={16} className={iconColor} />
                  </div>
                  <div className="flex-1 min-w-0 text-sm font-medium leading-snug whitespace-pre-line break-words">
                    {t.message}
                  </div>
                  {t.onUndo && (
                    <button
                      onClick={() => handleUndoClick(t.id, t.onUndo!)}
                      className="flex items-center gap-1 px-2 py-1 -my-1 rounded-md bg-white/15 hover:bg-white/25 transition-colors text-xs font-bold uppercase tracking-wider shrink-0"
                    >
                      <Undo2 size={12} />
                      Undo
                    </button>
                  )}
                  <button
                    onClick={() => dismiss(t.id)}
                    className="p-1 -mt-1 -mr-1 text-white/70 hover:text-white transition-colors shrink-0"
                    aria-label="Dismiss"
                  >
                    <X size={16} />
                  </button>
                </motion.div>
              );
            })}
          </AnimatePresence>
        </div>
      </Portal>
    </ToastContext.Provider>
  );
}

export function useToast(): ToastContextType {
  const ctx = useContext(ToastContext);
  if (!ctx) throw new Error("useToast must be used within ToastProvider");
  return ctx;
}
