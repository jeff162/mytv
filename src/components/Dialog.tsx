/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useId, useRef, useState } from "react";
import { AnimatePresence, motion } from "motion/react";
import { Loader2, Save, X } from "lucide-react";
import { cn } from "../lib/utils";
import Portal from "./Portal";

const WIDTHS = { sm: "max-w-sm", md: "max-w-md", lg: "max-w-lg" } as const;

// The shell every dialog shares (ui-patterns.md → Modals & Overlays): the
// backdrop, and a panel no taller than 85% of the screen whose body scrolls
// between a pinned top and footer. It is drawn in a portal on the body, so
// dialogs stack in the order they open, one over another, above any page.
// Render it inside AnimatePresence for its exit animation.
// - A panel gives `onClose`, and gets the top bar: X at the left, the title,
//   and its actions at the right. A small confirmation leaves it out and has
//   its own Cancel.
// - With `unsaved`, a tap outside does nothing and X asks before discarding.
//   Saving calls the caller's own close, which does not ask.
// - The panel does not clip what it holds, so a list opening from the footer
//   (ServicePicker in Update Progress) can extend past it; a header or footer
//   with a background of its own rounds its corners to match the panel.
export default function Dialog({
  width = "md",
  labelledBy,
  label,
  title,
  subtitle,
  leading,
  actions,
  unsaved = false,
  onClose,
  closesOnOutsideTap = true,
  onDismiss,
  header,
  footer,
  bodyClassName,
  bodyScrolls = true,
  children,
}: {
  width?: keyof typeof WIDTHS;
  // Names a dialog with no `title`: the id of a heading inside it, or text.
  labelledBy?: string;
  label?: string;
  title?: string;
  subtitle?: string;
  // Beside the X, such as Share's Back.
  leading?: React.ReactNode;
  actions?: React.ReactNode;
  unsaved?: boolean;
  onClose?: () => void;
  closesOnOutsideTap?: boolean;
  // Closes a dialog that has no top bar on a tap outside it.
  onDismiss?: () => void;
  // Pinned below the top bar.
  header?: React.ReactNode;
  footer?: React.ReactNode;
  bodyClassName?: string;
  // Off for a dialog whose body keeps its own scrolling parts, such as a
  // list under fixed tabs, and so needs the body's height bounded instead.
  bodyScrolls?: boolean;
  children: React.ReactNode;
}) {
  const titleId = useId();
  const { confirmDiscard, discardPrompt } = useConfirmDiscard(unsaved);
  const dismiss = onClose ? (closesOnOutsideTap && !unsaved ? onClose : undefined) : onDismiss;
  // Selecting text and letting go outside the panel is a click on the
  // backdrop too, so a tap outside has to start there.
  const pressedOutside = useRef(false);
  return (
    <Portal>
      <motion.div
        initial={{ opacity: 0 }}
        animate={{ opacity: 1 }}
        exit={{ opacity: 0 }}
        onPointerDown={(e) => {
          pressedOutside.current = e.target === e.currentTarget;
        }}
        onClick={() => {
          if (pressedOutside.current) dismiss?.();
        }}
        className="fixed inset-0 z-[110] flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm"
      >
        <motion.div
          initial={{ y: 20, opacity: 0 }}
          animate={{ y: 0, opacity: 1 }}
          exit={{ y: 20, opacity: 0 }}
          onClick={(e) => e.stopPropagation()}
          role="dialog"
          aria-modal="true"
          aria-labelledby={title ? titleId : labelledBy}
          aria-label={label}
          className={cn(
            "relative w-full max-h-[85vh] flex flex-col rounded-3xl bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 shadow-2xl",
            WIDTHS[width],
          )}
        >
          {onClose && (
            <div
              className={cn(
                "shrink-0 flex items-center gap-1 p-3",
                title && "border-b border-zinc-100 dark:border-zinc-800",
              )}
            >
              <button
                type="button"
                onClick={() => confirmDiscard(onClose)}
                aria-label="Close"
                title="Close"
                className={BAR_BUTTON}
              >
                <X size={20} />
              </button>
              {leading}
              <div className="flex-1 min-w-0 px-1">
                {title && (
                  <h2
                    id={titleId}
                    className="text-lg leading-tight font-bold text-zinc-900 dark:text-zinc-100 truncate"
                  >
                    {title}
                  </h2>
                )}
                {subtitle && (
                  <p className="text-xs text-zinc-500 dark:text-zinc-400 truncate">{subtitle}</p>
                )}
              </div>
              {actions}
            </div>
          )}
          {header && <div className="shrink-0">{header}</div>}
          <div
            className={cn(
              "flex-1 min-h-0",
              bodyScrolls ? "overflow-y-auto" : "flex flex-col",
              // Keeps the scroll bar inside the panel's corners.
              !header && !onClose && "rounded-t-3xl",
              !footer && "rounded-b-3xl",
              bodyClassName,
            )}
          >
            {children}
          </div>
          {footer && <div className="shrink-0">{footer}</div>}
        </motion.div>
      </motion.div>
      {discardPrompt}
    </Portal>
  );
}

// An icon button in a dialog's top bar.
export const BAR_BUTTON =
  "shrink-0 w-10 h-10 flex items-center justify-center rounded-xl text-zinc-500 dark:text-zinc-400 hover:text-zinc-900 dark:hover:text-zinc-100 hover:bg-zinc-100 dark:hover:bg-zinc-800 transition-colors";

// Save in a dialog's top bar: grey until there is something to save.
export function DialogSaveButton({
  enabled,
  busy = false,
  form,
  onClick,
}: {
  enabled: boolean;
  busy?: boolean;
  // The id of the form it submits, in place of `onClick`.
  form?: string;
  onClick?: () => void;
}) {
  return (
    <button
      type={form ? "submit" : "button"}
      form={form}
      onClick={onClick}
      disabled={!enabled || busy}
      aria-label="Save"
      title="Save"
      className={cn(
        "shrink-0 w-10 h-10 flex items-center justify-center rounded-xl transition-colors",
        enabled
          ? "bg-indigo-600 text-white hover:bg-indigo-700"
          : "text-zinc-300 dark:text-zinc-600",
      )}
    >
      {busy ? <Loader2 size={20} className="animate-spin" /> : <Save size={20} />}
    </button>
  );
}

// Runs an action that would lose unsaved changes only once the user agrees.
// `discardPrompt` is the question, to be rendered by the caller.
export function useConfirmDiscard(unsaved: boolean) {
  const [action, setAction] = useState<(() => void) | null>(null);
  const confirmDiscard = (next: () => void) => {
    if (unsaved) setAction(() => next);
    else next();
  };
  const discardPrompt = (
    <AnimatePresence>
      {action && (
        <Dialog
          width="sm"
          labelledBy="discard-title"
          bodyClassName="p-6"
          onDismiss={() => setAction(null)}
        >
          <h3
            id="discard-title"
            className="text-lg font-bold text-center text-zinc-900 dark:text-zinc-100"
          >
            Discard changes?
          </h3>
          <div className="mt-6 flex gap-2">
            <button
              type="button"
              autoFocus
              onClick={() => setAction(null)}
              className="flex-1 px-4 py-3 rounded-2xl border border-zinc-200 dark:border-zinc-800 text-zinc-700 dark:text-zinc-300 font-bold hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
            >
              Keep editing
            </button>
            <button
              type="button"
              onClick={() => {
                setAction(null);
                action();
              }}
              className="flex-1 px-4 py-3 rounded-2xl bg-red-600 text-white font-bold hover:bg-red-700 transition-colors"
            >
              Discard
            </button>
          </div>
        </Dialog>
      )}
    </AnimatePresence>
  );
  return { confirmDiscard, discardPrompt };
}
