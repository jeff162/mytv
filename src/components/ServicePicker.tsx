/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useState, useEffect } from "react";
import { useLibrary } from "../lib/LibraryContext";
import { MAJOR_SERVICES } from "./SourceManager";
import { Plus, Tv, Clapperboard, Check, ChevronDown, Wand2 } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import { cn } from "../lib/utils";

interface ServicePickerProps {
  value: string;
  onChange: (value: string) => void;
  tmdbSuggestion?: string;
  networkSuggestionSource?: string;
  label?: string;
}

export default function ServicePicker({
  value,
  onChange,
  tmdbSuggestion,
  networkSuggestionSource,
  label = "Streaming Service",
}: ServicePickerProps) {
  const { sources } = useLibrary();
  const [isOpen, setIsOpen] = useState(false);
  const [view, setView] = useState<"list" | "add">("list");
  const [newServiceName, setNewServiceName] = useState("");

  // Reset view when closing
  useEffect(() => {
    if (!isOpen) {
      setTimeout(() => setView("list"), 200);
    }
  }, [isOpen]);

  const handleSelect = (name: string) => {
    onChange(name);
    setIsOpen(false);
  };

  const handleAddNew = () => {
    if (newServiceName.trim()) {
      onChange(newServiceName.trim());
      setNewServiceName("");
      setIsOpen(false);
    }
  };

  // Unique list of options to show in dropdown
  const existingNames = new Set(sources.map((s) => s.name.toLowerCase()));

  // Potential suggestions from popular services that aren't already sources
  const popularSuggestions = MAJOR_SERVICES.filter((s) => !existingNames.has(s.name.toLowerCase()));

  // The actual selected source if it exists
  const selectedSource = sources.find((s) => s.name.toLowerCase() === value.toLowerCase());

  return (
    <div className="space-y-1.5 relative">
      <label className="text-[10px] uppercase font-bold text-zinc-400 px-1">{label}</label>

      <div className="relative">
        <button
          type="button"
          onClick={() => setIsOpen(!isOpen)}
          className={cn(
            "w-full flex items-center justify-between bg-zinc-50 dark:bg-zinc-800 border-2 rounded-xl px-4 py-3 text-left transition-all",
            isOpen
              ? "border-indigo-500 shadow-lg"
              : "border-zinc-100 dark:border-zinc-700 hover:border-zinc-200 dark:hover:border-zinc-600",
          )}
        >
          <div className="flex items-center gap-2 overflow-hidden">
            <div
              className={cn(
                "p-1.5 rounded-lg flex-shrink-0",
                selectedSource
                  ? selectedSource.type === "ota"
                    ? "bg-amber-100 text-amber-600 dark:bg-amber-900/30"
                    : "bg-indigo-100 text-indigo-600 dark:bg-indigo-900/30"
                  : "bg-zinc-200 dark:bg-zinc-700 text-zinc-500",
              )}
            >
              {selectedSource?.type === "ota" ? <Tv size={14} /> : <Clapperboard size={14} />}
            </div>
            <span className="font-bold text-zinc-900 dark:text-zinc-100 truncate">
              {value ? (
                <div className="flex flex-col leading-none">
                  {networkSuggestionSource && (
                    <span className="text-[8px] font-black uppercase text-indigo-500 tracking-widest mb-0.5">
                      Preference for {networkSuggestionSource}
                    </span>
                  )}
                  <span>{value}</span>
                </div>
              ) : tmdbSuggestion ? (
                `Suggested: ${tmdbSuggestion}`
              ) : (
                "Select a service..."
              )}
            </span>
          </div>
          <div className="flex items-center gap-2">
            {value && tmdbSuggestion && value !== tmdbSuggestion && (
              <button
                type="button"
                onClick={(e) => {
                  e.stopPropagation();
                  handleSelect(tmdbSuggestion);
                }}
                className="text-[10px] text-orange-500 font-bold bg-orange-50 dark:bg-orange-500/10 px-1.5 py-0.5 rounded border border-orange-100 dark:border-orange-500/20 whitespace-nowrap hover:bg-orange-100 dark:hover:bg-orange-500/20 active:scale-95 transition-all"
                title={`Click to use TMDB suggestion: ${tmdbSuggestion}`}
              >
                Override
              </button>
            )}
            <ChevronDown
              size={18}
              className={cn("text-zinc-400 transition-transform", isOpen && "rotate-180")}
            />
          </div>
        </button>

        <AnimatePresence>
          {isOpen && (
            <>
              <div className="fixed inset-0 z-40" onClick={() => setIsOpen(false)} />
              <motion.div
                initial={{ opacity: 0, y: -10, scale: 0.95 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={{ opacity: 0, y: -10, scale: 0.95 }}
                className="absolute z-50 left-0 right-0 mt-2 bg-white dark:bg-zinc-900 rounded-2xl shadow-2xl border border-zinc-100 dark:border-zinc-800 overflow-hidden max-h-[250px] flex flex-col"
              >
                <div className="overflow-y-auto flex-1 p-2">
                  <AnimatePresence mode="wait">
                    {view === "list" ? (
                      <motion.div
                        key="list"
                        initial={{ opacity: 0, x: -10 }}
                        animate={{ opacity: 1, x: 0 }}
                        exit={{ opacity: 0, x: -10 }}
                        className="space-y-1"
                      >
                        {/* TMDB Suggestion if not in sources */}
                        {tmdbSuggestion && !existingNames.has(tmdbSuggestion.toLowerCase()) && (
                          <button
                            onClick={() => handleSelect(tmdbSuggestion)}
                            className="w-full flex items-center justify-between p-3 rounded-xl hover:bg-indigo-50 dark:hover:bg-indigo-900/20 group transition-colors text-left"
                          >
                            <div className="flex items-center gap-3">
                              <div className="p-2 bg-indigo-100 text-indigo-600 dark:bg-indigo-900/40 rounded-lg">
                                <Wand2 size={16} />
                              </div>
                              <div>
                                <p className="text-[9px] font-black text-indigo-600 dark:text-indigo-400 uppercase tracking-widest leading-none mb-1">
                                  AI Suggestion
                                </p>
                                <p className="font-bold text-zinc-900 dark:text-zinc-100 leading-none">
                                  {tmdbSuggestion}
                                </p>
                              </div>
                            </div>
                            {value === tmdbSuggestion && (
                              <Check size={16} className="text-indigo-600" />
                            )}
                          </button>
                        )}

                        {/* Existing Sources */}
                        {sources.length > 0 && (
                          <div className="py-1">
                            <p className="px-3 py-1 text-[9px] uppercase font-black text-zinc-400 tracking-widest">
                              My Sources
                            </p>
                            {sources.map((source) => (
                              <button
                                key={source.id}
                                onClick={() => handleSelect(source.name)}
                                className={cn(
                                  "w-full flex items-center justify-between p-3 rounded-xl transition-colors text-left",
                                  value === source.name
                                    ? "bg-zinc-100 dark:bg-zinc-800"
                                    : "hover:bg-zinc-50 dark:hover:bg-zinc-800/50",
                                )}
                              >
                                <div className="flex items-center gap-3">
                                  <div
                                    className={cn(
                                      "p-2 rounded-lg",
                                      source.type === "ota"
                                        ? "bg-amber-50 text-amber-600 dark:bg-amber-900/30"
                                        : "bg-indigo-50 text-indigo-600 dark:bg-indigo-900/30",
                                    )}
                                  >
                                    {source.type === "ota" ? (
                                      <Tv size={16} />
                                    ) : (
                                      <Clapperboard size={16} />
                                    )}
                                  </div>
                                  <span className="font-bold text-zinc-900 dark:text-zinc-100">
                                    {source.name}
                                  </span>
                                </div>
                                {value === source.name && (
                                  <Check size={16} className="text-indigo-600" />
                                )}
                              </button>
                            ))}
                          </div>
                        )}

                        <button
                          onClick={() => setView("add")}
                          className="w-full flex items-center justify-center gap-2 py-4 text-xs font-black uppercase tracking-widest text-indigo-600 dark:text-indigo-400 hover:bg-indigo-50/50 dark:hover:bg-indigo-900/20 rounded-xl transition-all"
                        >
                          <Plus size={16} />
                          Add or Search More
                        </button>
                      </motion.div>
                    ) : (
                      <motion.div
                        key="add"
                        initial={{ opacity: 0, x: 10 }}
                        animate={{ opacity: 1, x: 0 }}
                        exit={{ opacity: 0, x: 10 }}
                        className="space-y-4"
                      >
                        <button
                          onClick={() => setView("list")}
                          className="flex items-center gap-1 text-[10px] font-black uppercase tracking-widest text-zinc-400 hover:text-zinc-900 dark:hover:text-zinc-100 mb-2 px-2"
                        >
                          <ChevronDown size={14} className="rotate-90" />
                          Back to Sources
                        </button>

                        <div className="py-1">
                          <p className="px-3 py-1 text-[9px] uppercase font-black text-zinc-400 tracking-widest">
                            Popular Services
                          </p>
                          <div className="grid grid-cols-2 gap-1 p-1">
                            {popularSuggestions.map((service) => (
                              <button
                                key={service.name}
                                onClick={() => handleSelect(service.name)}
                                className={cn(
                                  "flex items-center gap-2 p-3 rounded-xl text-left font-bold transition-all border border-transparent",
                                  value === service.name
                                    ? "bg-indigo-50 dark:bg-indigo-900/20 border-indigo-200 dark:border-indigo-800 text-indigo-600"
                                    : "text-zinc-600 dark:text-zinc-400 hover:bg-zinc-50 dark:hover:bg-zinc-800/50",
                                )}
                              >
                                <span className="truncate text-sm">{service.name}</span>
                              </button>
                            ))}
                          </div>
                        </div>

                        <div className="p-2 pt-0 sticky bottom-0 bg-white dark:bg-zinc-900">
                          <p className="px-3 py-1 text-[9px] uppercase font-black text-zinc-400 tracking-widest mb-1">
                            Custom Service
                          </p>
                          <div className="flex gap-2">
                            <input
                              autoFocus
                              value={newServiceName}
                              onChange={(e) => setNewServiceName(e.target.value)}
                              placeholder="e.g. Plex, Criterion..."
                              className="flex-1 bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl px-3 py-2 text-sm focus:border-indigo-500 outline-none transition-all"
                              onKeyDown={(e) => {
                                if (e.key === "Enter") handleAddNew();
                              }}
                            />
                            <button
                              onClick={handleAddNew}
                              disabled={!newServiceName.trim()}
                              className="bg-indigo-600 text-white px-4 rounded-xl text-xs font-black uppercase tracking-widest disabled:opacity-50 transition-all hover:bg-indigo-700"
                            >
                              Add
                            </button>
                          </div>
                        </div>
                      </motion.div>
                    )}
                  </AnimatePresence>
                </div>
              </motion.div>
            </>
          )}
        </AnimatePresence>
      </div>
    </div>
  );
}
