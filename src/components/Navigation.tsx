/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Settings as SettingsIcon, Library, Tv, Lightbulb } from "lucide-react";
import { cn } from "../lib/utils";

interface NavProps {
  activeTab: string;
  onTabChange: (tab: string) => void;
  showRecommendations?: boolean;
  pendingRecommendationsCount?: number;
}

export default function Navigation({
  activeTab,
  onTabChange,
  showRecommendations = true,
  pendingRecommendationsCount = 0,
}: NavProps) {
  const tabs = [
    { id: "watch-now", label: "Home", icon: Tv },
    { id: "library", label: "Library", icon: Library },
    { id: "recommendations", label: "Recs", icon: Lightbulb },
    { id: "settings", label: "Settings", icon: SettingsIcon },
  ].filter((tab) => tab.id !== "recommendations" || showRecommendations);

  return (
    <nav className="fixed bottom-0 left-0 right-0 bg-white dark:bg-zinc-900 border-t border-zinc-200 dark:border-zinc-800 pb-safe z-50">
      <div className="flex justify-around items-center h-16">
        {tabs.map((tab) => {
          const Icon = tab.icon;
          const isActive = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              onClick={() => onTabChange(tab.id)}
              id={`nav-tab-${tab.id}`}
              className={cn(
                "flex flex-col items-center justify-center w-full h-full transition-colors relative",
                isActive
                  ? "text-indigo-600 dark:text-indigo-400"
                  : "text-zinc-500 hover:text-zinc-700 dark:text-zinc-400 dark:hover:text-zinc-200",
              )}
            >
              <div className="relative">
                <Icon size={20} className={cn("mb-1", isActive && "scale-110")} />
                {tab.id === "recommendations" && pendingRecommendationsCount > 0 && (
                  <div className="absolute -top-1 -right-1 w-2 h-2 bg-red-500 rounded-full"></div>
                )}
              </div>
              <span className="text-[10px] font-medium uppercase tracking-wider">{tab.label}</span>
            </button>
          );
        })}
      </div>
    </nav>
  );
}
