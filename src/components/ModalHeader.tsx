/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React from "react";
import { cn } from "../lib/utils";

interface ModalHeaderProps {
  title: React.ReactNode;
  leftContent?: React.ReactNode;
  rightContent?: React.ReactNode;
  className?: string;
}

export default function ModalHeader({
  title,
  leftContent,
  rightContent,
  className,
}: ModalHeaderProps) {
  return (
    <header
      className={cn(
        "h-[64px] px-4 border-b border-zinc-100 dark:border-zinc-900 flex items-center justify-between gap-4 bg-white dark:bg-zinc-950 sticky top-0 z-40 shrink-0",
        className,
      )}
    >
      <div className="flex items-center gap-2">
        {leftContent}
        <h1 className="text-2xl font-bold text-zinc-900 dark:text-zinc-100 italic tracking-tight truncate">
          {title}
        </h1>
      </div>
      {rightContent && <div className="flex items-center gap-2 shrink-0">{rightContent}</div>}
    </header>
  );
}
