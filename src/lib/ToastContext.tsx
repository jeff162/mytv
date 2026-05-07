/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Lightweight toast system. Replaces the ~25 `alert()` call sites
// scattered across components — most of them surfacing operation
// failures or completion messages — with a non-blocking, animated
// banner.
//
// Three intent-flavoured helpers:
//   toast.error(msg)   — red, for failures and validation rejections
//   toast.success(msg) — green, for completed operations
//   toast.info(msg)    — indigo, for advisory / "we queued this" notes
//
// Each toast auto-dismisses after `DURATION_MS`. Multiple toasts
// stack vertically; pressing the X dismisses any of them early.
//
// Confirmations (yes/no) still use `window.confirm` — those need a
// blocking decision, which a toast can't provide. The 6 confirm()
// call sites are left alone.

import React, { createContext, useCallback, useContext, useState } from 'react';
import { motion, AnimatePresence } from 'motion/react';
import { X, CheckCircle2, AlertCircle, Info } from 'lucide-react';
import Portal from '../components/Portal';
import { cn } from './utils';

const DURATION_MS = 3000;

export type ToastVariant = 'error' | 'success' | 'info';

interface ToastItem {
  id: number;
  message: string;
  variant: ToastVariant;
}

interface ToastContextType {
  show: (message: string, variant?: ToastVariant) => void;
  error: (message: string) => void;
  success: (message: string) => void;
  info: (message: string) => void;
}

const ToastContext = createContext<ToastContextType | undefined>(undefined);

let nextId = 1;

const variantStyles: Record<ToastVariant, { bg: string; iconColor: string; Icon: typeof CheckCircle2 }> = {
  error:   { bg: 'bg-red-600',     iconColor: 'text-white', Icon: AlertCircle  },
  success: { bg: 'bg-green-600',   iconColor: 'text-white', Icon: CheckCircle2 },
  info:    { bg: 'bg-indigo-600',  iconColor: 'text-white', Icon: Info         },
};

export function ToastProvider({ children }: { children: React.ReactNode }) {
  const [toasts, setToasts] = useState<ToastItem[]>([]);

  const dismiss = useCallback((id: number) => {
    setToasts((prev) => prev.filter((t) => t.id !== id));
  }, []);

  const show = useCallback((message: string, variant: ToastVariant = 'info') => {
    const id = nextId++;
    setToasts((prev) => [...prev, { id, message, variant }]);
    setTimeout(() => dismiss(id), DURATION_MS);
  }, [dismiss]);

  const value: ToastContextType = {
    show,
    error: (msg) => show(msg, 'error'),
    success: (msg) => show(msg, 'success'),
    info: (msg) => show(msg, 'info'),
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
                  className={cn('text-white px-4 py-3 rounded-2xl shadow-xl flex items-start gap-3 pointer-events-auto', bg)}
                >
                  <div className="bg-white/20 p-1.5 rounded-full shrink-0">
                    <Icon size={16} className={iconColor} />
                  </div>
                  <div className="flex-1 min-w-0 text-sm font-medium leading-snug whitespace-pre-line break-words">
                    {t.message}
                  </div>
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
  if (!ctx) throw new Error('useToast must be used within ToastProvider');
  return ctx;
}
