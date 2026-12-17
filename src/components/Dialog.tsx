/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React from "react";
import { motion } from "motion/react";
import { cn } from "../lib/utils";
import Portal from "./Portal";

const WIDTHS = { sm: "max-w-sm", md: "max-w-md", lg: "max-w-lg" } as const;

// The shell every dialog shares (ui-patterns.md → Modals & Overlays): the
// backdrop, and a panel no taller than 85% of the screen whose body scrolls
// between a pinned header and footer, so the buttons stay on a short phone
// screen. It is drawn in a portal on the body, so dialogs stack in the order
// they open, one over another, above any page. Render it inside
// AnimatePresence for its exit animation.
// - The panel does not clip what it holds, so a list opening from the footer
//   (ServicePicker in Update Progress) can hang below it; a header or footer
//   with a background of its own rounds its corners to match the panel.
export default function Dialog({
  width = "md",
  labelledBy,
  label,
  onDismiss,
  header,
  footer,
  bodyClassName,
  bodyScrolls = true,
  children,
}: {
  width?: keyof typeof WIDTHS;
  // The id of the dialog's title, or failing one, a name for it.
  labelledBy?: string;
  label?: string;
  // Closes the dialog on a tap outside it. Left out where the dialog holds
  // input a stray tap would lose.
  onDismiss?: () => void;
  header?: React.ReactNode;
  footer?: React.ReactNode;
  bodyClassName?: string;
  // Off for a dialog whose body keeps its own scrolling parts, such as a
  // list under fixed tabs, and so needs the body's height bounded instead.
  bodyScrolls?: boolean;
  children: React.ReactNode;
}) {
  return (
    <Portal>
      <motion.div
        initial={{ opacity: 0 }}
        animate={{ opacity: 1 }}
        exit={{ opacity: 0 }}
        onClick={onDismiss}
        className="fixed inset-0 z-[110] flex items-center justify-center p-4 bg-black/60 backdrop-blur-sm"
      >
        <motion.div
          initial={{ y: 20, opacity: 0 }}
          animate={{ y: 0, opacity: 1 }}
          exit={{ y: 20, opacity: 0 }}
          onClick={(e) => e.stopPropagation()}
          role="dialog"
          aria-modal="true"
          aria-labelledby={labelledBy}
          aria-label={label}
          className={cn(
            "relative w-full max-h-[85vh] flex flex-col rounded-3xl bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 shadow-2xl",
            WIDTHS[width],
          )}
        >
          {header && <div className="shrink-0">{header}</div>}
          <div
            className={cn(
              "flex-1 min-h-0",
              bodyScrolls ? "overflow-y-auto" : "flex flex-col",
              // Keeps the scroll bar inside the panel's corners.
              !header && "rounded-t-3xl",
              !footer && "rounded-b-3xl",
              bodyClassName,
            )}
          >
            {children}
          </div>
          {footer && <div className="shrink-0">{footer}</div>}
        </motion.div>
      </motion.div>
    </Portal>
  );
}
