/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useMemo, useState, useEffect, useRef } from "react";
import { motion, AnimatePresence } from "motion/react";
import { Plus, Trash2, Tv, Clapperboard, X, ChevronLeft, ArrowUpDown, Pencil } from "lucide-react";
import PageHeader from "./PageHeader";
import { useLibrary } from "../lib/LibraryContext";
import { useToast } from "../lib/ToastContext";
import { cn, getSeasonLabel } from "../lib/utils";
import type { Source, SourceType } from "../lib/types";
import { getEffectiveActive, getEffectiveSource, getRelationshipLabel } from "../lib/sourceGraph";
import { getShowsToRestoreOnReactivation } from "../lib/sourceReactivation";

export const MAJOR_SERVICES: Array<{ name: string; type: "streaming" | "ota" }> = [
  { name: "Netflix", type: "streaming" },
  { name: "Disney+", type: "streaming" },
  { name: "Prime Video", type: "streaming" },
  { name: "Hulu", type: "streaming" },
  { name: "Apple TV+", type: "streaming" },
  { name: "Max", type: "streaming" },
  { name: "Paramount+", type: "streaming" },
  { name: "Peacock", type: "streaming" },
  { name: "YouTube TV", type: "streaming" },
  { name: "Over the Air", type: "ota" },
];

type SortMode = "inUse" | "alpha";
type RelationshipMode = "none" | "alias" | "provider";

type DisplayItem = {
  key: string;
  name: string;
  type: "streaming" | "ota";
  source?: Source;
};

interface RestoreSummaryItem {
  id: string;
  title: string;
  badge: {
    type: "season" | "episode";
    label: string;
    season?: number;
    seasonLabel?: string;
    count?: number;
  };
}

interface EditSourceDraft {
  name: string;
  type: SourceType;
  networkName: string;
  relationshipMode: RelationshipMode;
  relatedSourceId: string;
}

const CONFIRM_TIMEOUT_MS = 3000;

export default function SourceManager({ onClose }: { onClose: () => void }) {
  const { shows, sources, loading, addSource, updateSource, deleteSource, restore } = useLibrary();
  const toast = useToast();
  const [isAdding, setIsAdding] = useState(false);
  const [newSourceName, setNewSourceName] = useState("");
  const [newSourceType, setNewSourceType] = useState<"streaming" | "ota">("streaming");
  const [newNetworkName, setNewNetworkName] = useState("");
  const [confirmingSuspend, setConfirmingSuspend] = useState<string | null>(null);
  const [confirmingDelete, setConfirmingDelete] = useState<string | null>(null);
  const [sortMode, setSortMode] = useState<SortMode>("inUse");
  const [restoreSummary, setRestoreSummary] = useState<{
    sourceName: string;
    shows: RestoreSummaryItem[];
  } | null>(null);
  const [editingSource, setEditingSource] = useState<Source | null>(null);
  const [editDraft, setEditDraft] = useState<EditSourceDraft | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const formRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (isAdding) {
      setTimeout(() => {
        inputRef.current?.focus();
        formRef.current?.scrollIntoView({ behavior: "smooth", block: "start" });
      }, 150);
    }
  }, [isAdding]);

  useEffect(() => {
    if (!confirmingSuspend) return;
    const t = setTimeout(() => setConfirmingSuspend(null), CONFIRM_TIMEOUT_MS);
    return () => clearTimeout(t);
  }, [confirmingSuspend]);

  useEffect(() => {
    if (!confirmingDelete) return;
    const t = setTimeout(() => setConfirmingDelete(null), CONFIRM_TIMEOUT_MS);
    return () => clearTimeout(t);
  }, [confirmingDelete]);

  const items = useMemo<DisplayItem[]>(() => {
    const byKey = new Map<string, DisplayItem>();
    for (const source of sources) {
      byKey.set(source.name.toLowerCase(), {
        key: source.name.toLowerCase(),
        name: source.name,
        type: source.type,
        source,
      });
    }
    for (const service of MAJOR_SERVICES) {
      const key = service.name.toLowerCase();
      if (!byKey.has(key)) {
        byKey.set(key, { key, name: service.name, type: service.type });
      }
    }
    return Array.from(byKey.values());
  }, [sources]);

  const grouped = useMemo<DisplayItem[]>(() => {
    const byName = (a: DisplayItem, b: DisplayItem) => a.name.localeCompare(b.name);
    if (sortMode === "alpha") return [...items].sort(byName);

    const groupOf = (item: DisplayItem) => {
      if (!item.source) return 2;
      return getEffectiveActive(item.source, sources) ? 0 : 1;
    };

    return [...items].sort((a, b) => {
      const ga = groupOf(a);
      const gb = groupOf(b);
      if (ga !== gb) return ga - gb;
      return byName(a, b);
    });
  }, [items, sortMode, sources]);

  const relationshipOptions = useMemo(
    () => sources.map((source) => ({ value: source.id, label: source.name })),
    [sources],
  );

  const handleAddCustom = async () => {
    const name = newSourceName.trim();
    if (!name) return;
    if (sources.some((source) => source.name.toLowerCase() === name.toLowerCase())) {
      toast.info(`"${name}" is already in your sources list.`);
      return;
    }
    const networkName = newSourceType === "ota" ? newNetworkName.trim() || null : null;
    setIsAdding(false);
    setNewSourceName("");
    setNewNetworkName("");
    const created = await addSource({ name, type: newSourceType, isActive: 1, networkName });
    if (!created) toast.error("Failed to add source. Try again.");
  };

  const activate = async (source: Source) => {
    const pendingRestores = getShowsToRestoreOnReactivation(shows, sources, source);

    try {
      await updateSource(source.id, { isActive: 1, suspendedAt: null });
      if (pendingRestores.length > 0) {
        await Promise.all(pendingRestores.map(({ show }) => restore(show)));
        setRestoreSummary({
          sourceName: source.name,
          shows: pendingRestores.map(({ show, badge }) => ({
            id: show.id,
            title: show.title,
            badge: {
              ...badge,
              seasonLabel:
                badge.type === "season" && badge.season != null
                  ? getSeasonLabel(show.tmdbData, badge.season)
                  : undefined,
            },
          })),
        });
      }
    } catch {
      toast.error("Unable to update source status. Try again.");
    }
  };

  const suspend = async (source: Source) => {
    try {
      await updateSource(source.id, { isActive: 0, suspendedAt: Date.now() });
    } catch {
      toast.error("Unable to update source status. Try again.");
    }
  };

  const handleTilePress = async (item: DisplayItem) => {
    if (!item.source) {
      const created = await addSource({
        name: item.name,
        type: item.type,
        isActive: 1,
        networkName: null,
      });
      if (!created) toast.error("Failed to add source. Try again.");
      return;
    }

    const suspendTarget = item.source.aliasForSourceId
      ? getEffectiveSource(item.source, sources)
      : item.source;
    const isCurrentlyActive = getEffectiveActive(item.source, sources);

    if (!isCurrentlyActive) {
      let activateTarget = item.source.aliasForSourceId
        ? getEffectiveSource(item.source, sources)
        : item.source;
      if (item.source.providedBySourceId && item.source.isActive === 1) {
        const provider = sources.find(
          (candidate) => candidate.id === item.source?.providedBySourceId,
        );
        if (provider && !getEffectiveActive(provider, sources)) {
          activateTarget = provider.aliasForSourceId
            ? getEffectiveSource(provider, sources)
            : provider;
        }
      }
      activate(activateTarget);
      return;
    }

    if (confirmingSuspend === suspendTarget.id) {
      setConfirmingSuspend(null);
      suspend(suspendTarget);
    } else {
      setConfirmingSuspend(suspendTarget.id);
      setConfirmingDelete(null);
    }
  };

  const handleTrashPress = (e: React.MouseEvent, source: Source) => {
    e.stopPropagation();
    if (confirmingDelete === source.id) {
      setConfirmingDelete(null);
      deleteSource(source.id);
    } else {
      setConfirmingDelete(source.id);
      setConfirmingSuspend(null);
    }
  };

  const beginEdit = (e: React.MouseEvent, source: Source) => {
    e.stopPropagation();
    setConfirmingDelete(null);
    setConfirmingSuspend(null);
    setEditingSource(source);
    setEditDraft({
      name: source.name,
      type: source.type,
      networkName: source.networkName ?? "",
      relationshipMode: source.aliasForSourceId
        ? "alias"
        : source.providedBySourceId
          ? "provider"
          : "none",
      relatedSourceId: source.aliasForSourceId ?? source.providedBySourceId ?? "",
    });
  };

  const closeEdit = () => {
    setEditingSource(null);
    setEditDraft(null);
  };

  const saveEdit = async () => {
    if (!editingSource || !editDraft) return;
    const trimmedName = editDraft.name.trim();
    if (!trimmedName) {
      toast.info("Source name is required.");
      return;
    }

    const updates = {
      name: trimmedName,
      type: editDraft.type,
      networkName: editDraft.type === "ota" ? editDraft.networkName.trim() || null : null,
      aliasForSourceId:
        editDraft.relationshipMode === "alias" ? editDraft.relatedSourceId || null : null,
      providedBySourceId:
        editDraft.relationshipMode === "provider" ? editDraft.relatedSourceId || null : null,
    };

    try {
      await updateSource(editingSource.id, updates);
      closeEdit();
    } catch {
      toast.error("Unable to save source changes. Try again.");
    }
  };

  const renderTile = (item: DisplayItem) => {
    const source = item.source;
    const effectiveActive = source ? getEffectiveActive(source, sources) : false;
    const isAvailable = !source;
    const relationshipLabel = source ? getRelationshipLabel(source, sources) : null;
    const toggleTargetId = source
      ? source.aliasForSourceId
        ? getEffectiveSource(source, sources).id
        : source.id
      : null;
    const pendingSuspend = toggleTargetId ? confirmingSuspend === toggleTargetId : false;
    const pendingDelete = source ? confirmingDelete === source.id : false;

    return (
      <div
        key={item.key}
        role="button"
        tabIndex={0}
        onClick={() => handleTilePress(item)}
        onKeyDown={(e) => {
          if (e.key === "Enter" || e.key === " ") {
            e.preventDefault();
            handleTilePress(item);
          }
        }}
        className={cn(
          "relative flex flex-col items-center justify-center p-4 rounded-2xl border transition-all active:scale-95 min-h-[108px] cursor-pointer select-none focus:outline-none focus:ring-2 focus:ring-indigo-400",
          source &&
            effectiveActive &&
            "bg-white dark:bg-zinc-900 border-emerald-300 dark:border-emerald-800 shadow-sm",
          source &&
            !effectiveActive &&
            "bg-zinc-100 dark:bg-zinc-900/40 border-zinc-200 dark:border-zinc-800 opacity-60",
          isAvailable &&
            "bg-white dark:bg-zinc-900 border-zinc-200 dark:border-zinc-800 hover:border-indigo-400",
          pendingSuspend && "ring-2 ring-amber-400 border-amber-400",
        )}
      >
        {source && effectiveActive && (
          <span className="absolute top-2 left-2 w-2 h-2 bg-emerald-500 rounded-full" />
        )}
        {isAvailable && (
          <span className="absolute top-2 left-2 text-zinc-300 dark:text-zinc-700">
            <Plus size={12} />
          </span>
        )}
        {source && (
          <>
            <button
              onClick={(e) => beginEdit(e, source)}
              className="absolute top-1.5 right-9 p-1.5 rounded-lg text-zinc-300 hover:text-indigo-500 hover:bg-indigo-50 dark:text-zinc-600 dark:hover:bg-indigo-950/30 transition-all"
              title="Edit source"
            >
              <Pencil size={12} />
            </button>
            <button
              onClick={(e) => handleTrashPress(e, source)}
              className={cn(
                "absolute top-1.5 right-1.5 p-1.5 rounded-lg transition-all",
                pendingDelete
                  ? "bg-red-600 text-white"
                  : "text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:text-zinc-600 dark:hover:bg-red-950/30",
              )}
              title={pendingDelete ? "Tap again to delete" : "Remove source"}
            >
              <Trash2 size={pendingDelete ? 14 : 12} />
            </button>
          </>
        )}
        <div
          className={cn(
            "mb-1.5",
            source && effectiveActive ? "text-indigo-600 dark:text-indigo-400" : "text-zinc-400",
          )}
        >
          {item.type === "streaming" ? <Clapperboard size={24} /> : <Tv size={24} />}
        </div>
        <span
          className={cn(
            "text-sm font-bold text-center leading-tight px-1",
            source && effectiveActive
              ? "text-zinc-900 dark:text-zinc-100"
              : "text-zinc-600 dark:text-zinc-400",
          )}
        >
          {item.name}
        </span>
        {relationshipLabel && (
          <span className="text-[10px] text-zinc-500 mt-1 text-center leading-tight px-2">
            {relationshipLabel}
          </span>
        )}
        {pendingSuspend && (
          <span className="absolute bottom-1.5 inset-x-0 text-center text-[9px] font-black uppercase tracking-widest text-amber-600 dark:text-amber-400">
            Tap again
          </span>
        )}
      </div>
    );
  };

  return (
    <div className="fixed inset-0 z-[80] bg-zinc-50 dark:bg-zinc-950 flex flex-col">
      <PageHeader
        className="h-[64px] px-4 border-b border-zinc-100 dark:border-zinc-900 bg-white dark:bg-zinc-950 sticky top-0 z-40 mb-0 pt-3"
        hideProfile
        leftContent={
          <button
            onClick={onClose}
            className="p-2 -ml-2 text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors mt-0.5"
          >
            <ChevronLeft size={24} />
          </button>
        }
        title="Sources"
        subtitle="Tap to toggle • Edit to link • Trash to remove"
        rightContent={
          <button
            onClick={() => setSortMode((mode) => (mode === "inUse" ? "alpha" : "inUse"))}
            className="flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg text-[10px] font-black uppercase tracking-widest text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 bg-zinc-100 dark:bg-zinc-800 transition-colors"
            title="Toggle sort order"
          >
            <ArrowUpDown size={12} />
            {sortMode === "inUse" ? "In Use" : "A-Z"}
          </button>
        }
      />

      <div className="flex-1 overflow-y-auto pb-12">
        {loading && sources.length === 0 ? (
          <div className="py-12 text-center text-zinc-400">Loading...</div>
        ) : (
          <div className="px-4 pt-4 space-y-3">
            {sortMode === "inUse" ? (
              // Active and Suspended are the user's *primary* sources —
              // top-level rows with no alias or carrier link. Mapped
              // pulls all alias-of / carried-by rows into their own
              // group regardless of active state, since their state is
              // derived from whatever they point at and showing them
              // alongside primary sources made the Active group
              // misleading (suspending HBO Max doesn't actually drop
              // anything if Max is what you're watching).
              (["Active", "Mapped", "Suspended", "Available"] as const).map((label) => {
                const groupItems = grouped.filter((item) => {
                  if (label === "Available") return !item.source;
                  if (!item.source) return false;
                  const isMapped = !!(
                    item.source.aliasForSourceId || item.source.providedBySourceId
                  );
                  if (label === "Mapped") return isMapped;
                  if (isMapped) return false; // primary-only groups skip mapped rows
                  const active = getEffectiveActive(item.source, sources);
                  return label === "Active" ? active : !active;
                });
                if (groupItems.length === 0) return null;
                return (
                  <div key={label} className="space-y-2">
                    <h2 className="text-[10px] uppercase tracking-[0.3em] text-zinc-400 font-black pt-2">
                      {label}
                      <span className="ml-2 text-zinc-300 dark:text-zinc-600 normal-case tracking-normal">
                        {groupItems.length}
                      </span>
                    </h2>
                    <div className="grid grid-cols-2 gap-3">{groupItems.map(renderTile)}</div>
                  </div>
                );
              })
            ) : (
              <div className="grid grid-cols-2 gap-3">{grouped.map(renderTile)}</div>
            )}

            <div className="pt-6">
              {!isAdding ? (
                <button
                  onClick={() => setIsAdding(true)}
                  className="w-full p-4 border-2 border-dashed border-zinc-200 dark:border-zinc-800 rounded-2xl flex items-center justify-center gap-2 text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 hover:border-zinc-400 transition-all active:scale-[0.98]"
                >
                  <Plus size={18} />
                  <span className="font-bold text-sm">Add Custom Source</span>
                </button>
              ) : (
                <motion.div
                  ref={formRef}
                  initial={{ opacity: 0, y: 10 }}
                  animate={{ opacity: 1, y: 0 }}
                  className="p-5 bg-white dark:bg-zinc-900 rounded-2xl border border-zinc-200 dark:border-zinc-800 shadow-xl space-y-4"
                >
                  <div className="flex gap-2 p-1 bg-zinc-100 dark:bg-zinc-800 rounded-xl">
                    <button
                      onClick={() => setNewSourceType("streaming")}
                      className={cn(
                        "flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all",
                        newSourceType === "streaming"
                          ? "bg-white dark:bg-zinc-700 shadow-sm text-indigo-600"
                          : "text-zinc-500",
                      )}
                    >
                      Streaming
                    </button>
                    <button
                      onClick={() => setNewSourceType("ota")}
                      className={cn(
                        "flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all",
                        newSourceType === "ota"
                          ? "bg-white dark:bg-zinc-700 shadow-sm text-indigo-600"
                          : "text-zinc-500",
                      )}
                    >
                      OTA / Local
                    </button>
                  </div>

                  <div>
                    <label
                      htmlFor="source-name"
                      className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block"
                    >
                      Service Name
                    </label>
                    <input
                      id="source-name"
                      name="source-name"
                      ref={inputRef}
                      type="text"
                      value={newSourceName}
                      onChange={(e) => setNewSourceName(e.target.value)}
                      placeholder="e.g. Plex, Criterion..."
                      className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                    />
                  </div>

                  {newSourceType === "ota" && (
                    <div>
                      <label
                        htmlFor="source-network"
                        className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block"
                      >
                        Network (Optional)
                      </label>
                      <input
                        id="source-network"
                        name="source-network"
                        type="text"
                        value={newNetworkName}
                        onChange={(e) => setNewNetworkName(e.target.value)}
                        placeholder="e.g. CBS, ABC..."
                        className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                      />
                    </div>
                  )}

                  <p className="text-xs text-zinc-500 dark:text-zinc-400">
                    Add it first, then use Edit to mark it as the same service as another source or
                    as a channel carried by one of your providers.
                  </p>

                  <div className="flex gap-2 pt-2">
                    <button
                      onClick={() => setIsAdding(false)}
                      className="flex-1 px-4 py-2.5 rounded-xl border border-zinc-200 dark:border-zinc-800 text-zinc-600 font-bold hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
                    >
                      Cancel
                    </button>
                    <button
                      onClick={handleAddCustom}
                      disabled={!newSourceName.trim()}
                      className="flex-1 px-4 py-2.5 rounded-xl bg-indigo-600 text-white font-bold hover:bg-indigo-700 disabled:opacity-50 transition-colors shadow-lg shadow-indigo-500/20"
                    >
                      Add
                    </button>
                  </div>
                </motion.div>
              )}
            </div>
          </div>
        )}
      </div>

      <AnimatePresence>
        {editingSource && editDraft && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[95] bg-black/40 backdrop-blur-sm flex items-end sm:items-center justify-center p-4"
          >
            <motion.div
              initial={{ y: 20, opacity: 0 }}
              animate={{ y: 0, opacity: 1 }}
              exit={{ y: 20, opacity: 0 }}
              className="w-full max-w-lg rounded-3xl bg-white dark:bg-zinc-950 border border-zinc-200 dark:border-zinc-800 shadow-2xl overflow-hidden"
            >
              <div className="p-6 border-b border-zinc-200 dark:border-zinc-800 flex items-start justify-between gap-4">
                <div>
                  <p className="text-xs uppercase tracking-[0.35em] text-zinc-500 font-black">
                    Edit Source
                  </p>
                  <h2 className="mt-3 text-lg font-bold text-zinc-900 dark:text-zinc-100">
                    {editingSource.name}
                  </h2>
                  <p className="mt-2 text-sm text-zinc-600 dark:text-zinc-400">
                    Use “Same as” for synonyms like Max and HBO Max. Use “Provided by” for channels
                    that only exist through a provider like DirecTV or Fubo.
                  </p>
                </div>
                <button
                  onClick={closeEdit}
                  className="text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100"
                >
                  <X size={20} />
                </button>
              </div>

              <div className="p-6 space-y-4">
                <div>
                  <label className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block">
                    Service Name
                  </label>
                  <input
                    value={editDraft.name}
                    onChange={(e) =>
                      setEditDraft((draft) => (draft ? { ...draft, name: e.target.value } : draft))
                    }
                    className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                  />
                </div>

                <div className="flex gap-2 p-1 bg-zinc-100 dark:bg-zinc-800 rounded-xl">
                  <button
                    onClick={() =>
                      setEditDraft((draft) => (draft ? { ...draft, type: "streaming" } : draft))
                    }
                    className={cn(
                      "flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all",
                      editDraft.type === "streaming"
                        ? "bg-white dark:bg-zinc-700 shadow-sm text-indigo-600"
                        : "text-zinc-500",
                    )}
                  >
                    Streaming
                  </button>
                  <button
                    onClick={() =>
                      setEditDraft((draft) => (draft ? { ...draft, type: "ota" } : draft))
                    }
                    className={cn(
                      "flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all",
                      editDraft.type === "ota"
                        ? "bg-white dark:bg-zinc-700 shadow-sm text-indigo-600"
                        : "text-zinc-500",
                    )}
                  >
                    OTA / Local
                  </button>
                </div>

                {editDraft.type === "ota" && (
                  <div>
                    <label className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block">
                      Network (Optional)
                    </label>
                    <input
                      value={editDraft.networkName}
                      onChange={(e) =>
                        setEditDraft((draft) =>
                          draft ? { ...draft, networkName: e.target.value } : draft,
                        )
                      }
                      className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                    />
                  </div>
                )}

                <div>
                  <label className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block">
                    Relationship
                  </label>
                  <div className="grid grid-cols-3 gap-2">
                    {(
                      [
                        { value: "none", label: "Standalone" },
                        { value: "alias", label: "Same as" },
                        { value: "provider", label: "Provided by" },
                      ] as const
                    ).map((option) => (
                      <button
                        key={option.value}
                        onClick={() =>
                          setEditDraft((draft) =>
                            draft
                              ? {
                                  ...draft,
                                  relationshipMode: option.value,
                                  relatedSourceId:
                                    option.value === "none" ? "" : draft.relatedSourceId,
                                }
                              : draft,
                          )
                        }
                        className={cn(
                          "px-3 py-2 rounded-xl text-xs font-bold border transition-colors",
                          editDraft.relationshipMode === option.value
                            ? "border-indigo-500 text-indigo-600 bg-indigo-50 dark:bg-indigo-950/20"
                            : "border-zinc-200 dark:border-zinc-800 text-zinc-500",
                        )}
                      >
                        {option.label}
                      </button>
                    ))}
                  </div>
                </div>

                {editDraft.relationshipMode !== "none" && (
                  <div>
                    <label className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block">
                      {editDraft.relationshipMode === "alias"
                        ? "Matches Source"
                        : "Underlying Provider"}
                    </label>
                    <select
                      value={editDraft.relatedSourceId}
                      onChange={(e) =>
                        setEditDraft((draft) =>
                          draft ? { ...draft, relatedSourceId: e.target.value } : draft,
                        )
                      }
                      className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                    >
                      <option value="">Select a source</option>
                      {relationshipOptions
                        .filter((option) => option.value !== editingSource.id)
                        .map((option) => (
                          <option key={option.value} value={option.value}>
                            {option.label}
                          </option>
                        ))}
                    </select>
                  </div>
                )}
              </div>

              <div className="px-6 pb-6 flex gap-2">
                <button
                  onClick={closeEdit}
                  className="flex-1 px-4 py-3 rounded-2xl border border-zinc-200 dark:border-zinc-800 text-zinc-600 font-bold hover:bg-zinc-50 dark:hover:bg-zinc-900 transition-colors"
                >
                  Cancel
                </button>
                <button
                  onClick={saveEdit}
                  disabled={editDraft.relationshipMode !== "none" && !editDraft.relatedSourceId}
                  className="flex-1 px-4 py-3 rounded-2xl bg-indigo-600 text-white font-bold hover:bg-indigo-700 disabled:opacity-50 transition-colors"
                >
                  Save Changes
                </button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>

      <AnimatePresence>
        {restoreSummary && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[90] bg-black/40 backdrop-blur-sm flex items-center justify-center px-4 py-6"
          >
            <motion.div
              initial={{ y: 20, opacity: 0 }}
              animate={{ y: 0, opacity: 1 }}
              exit={{ y: 20, opacity: 0 }}
              className="w-full max-w-2xl rounded-3xl bg-white dark:bg-zinc-950 border border-zinc-200 dark:border-zinc-800 shadow-2xl overflow-hidden"
            >
              <div className="p-6 border-b border-zinc-200 dark:border-zinc-800">
                <div className="flex items-start justify-between gap-4">
                  <div>
                    <p className="text-xs uppercase tracking-[0.35em] text-zinc-500 font-black">
                      Source Reactivated
                    </p>
                    <h2 className="mt-3 text-lg font-bold text-zinc-900 dark:text-zinc-100">
                      {restoreSummary.sourceName} is available again
                    </h2>
                    <p className="mt-2 text-sm text-zinc-600 dark:text-zinc-400">
                      We restored {restoreSummary.shows.length} completed show
                      {restoreSummary.shows.length === 1 ? "" : "s"} because new episodes aired
                      while this source chain was unavailable.
                    </p>
                  </div>
                  <button
                    onClick={() => setRestoreSummary(null)}
                    className="text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100"
                    aria-label="Close summary"
                  >
                    <X size={20} />
                  </button>
                </div>
              </div>

              <div className="max-h-[55vh] overflow-y-auto p-6 space-y-4">
                {restoreSummary.shows.map((item) => (
                  <div
                    key={item.id}
                    className="flex items-center justify-between gap-4 rounded-3xl border border-zinc-200 dark:border-zinc-800 bg-zinc-50 dark:bg-zinc-900 p-4"
                  >
                    <div>
                      <p className="font-semibold text-zinc-900 dark:text-zinc-100">{item.title}</p>
                      <p className="text-[11px] text-zinc-500 dark:text-zinc-400 mt-1">
                        Restored to active tracking
                      </p>
                    </div>
                    <span className="text-[10px] font-bold uppercase tracking-[0.35em] px-3 py-1 rounded-full bg-emerald-100 text-emerald-700 dark:bg-emerald-900/30 dark:text-emerald-300">
                      {item.badge.type === "season"
                        ? `New Season${item.badge.seasonLabel ? ` ${item.badge.seasonLabel}` : ""}`
                        : `New Episodes${item.badge.count ? ` +${item.badge.count}` : ""}`}
                    </span>
                  </div>
                ))}
              </div>

              <div className="px-6 pb-6">
                <button
                  onClick={() => setRestoreSummary(null)}
                  className="w-full rounded-2xl bg-indigo-600 text-white px-4 py-3 font-bold hover:bg-indigo-700 transition-colors"
                >
                  Got it
                </button>
              </div>
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
