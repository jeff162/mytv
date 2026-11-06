/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React from "react";
import ProfileButton from "./ProfileButton";
import { cn } from "../lib/utils";

interface PageHeaderProps {
  title: React.ReactNode;
  subtitle: React.ReactNode;
  leftContent?: React.ReactNode;
  rightContent?: React.ReactNode;
  className?: string;
  hideProfile?: boolean;
}

export default function PageHeader({
  title,
  subtitle,
  leftContent,
  rightContent,
  className,
  hideProfile,
}: PageHeaderProps) {
  return (
    <header className={cn("mb-6 flex justify-between items-start gap-4 shrink-0", className)}>
      <div className="flex-1 min-w-0 flex items-start gap-3">
        {leftContent}
        {!hideProfile && !leftContent && (
          <div className="mt-1">
            <ProfileButton />
          </div>
        )}
        <div className="flex-1 min-w-0 mt-0.5">
          <div className="flex items-center gap-2 mb-1">
            <h1 className="text-2xl font-bold text-zinc-900 dark:text-zinc-100 italic tracking-tight truncate">
              {title}
            </h1>
          </div>
          <div className="text-[10px] text-zinc-500 font-bold tracking-widest truncate pb-1">
            {subtitle}
          </div>
        </div>
      </div>
      {rightContent && <div className="flex items-center gap-2 shrink-0">{rightContent}</div>}
    </header>
  );
}
