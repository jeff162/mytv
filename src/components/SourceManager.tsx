/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect, useRef } from 'react';
import { motion, AnimatePresence } from 'motion/react';
import { Plus, Trash2, Power, PowerOff, Tv, Clapperboard, Check, X, ChevronLeft, Search } from 'lucide-react';
import PageHeader from './PageHeader';
import { useLibrary } from '../lib/LibraryContext';
import { useToast } from '../lib/ToastContext';
import { cn, getNewReleaseBadge, hasNewContentSince, getSeasonLabel } from '../lib/utils';

export const MAJOR_SERVICES = [
  { name: 'Netflix', type: 'streaming' },
  { name: 'Disney+', type: 'streaming' },
  { name: 'Prime Video', type: 'streaming' },
  { name: 'Hulu', type: 'streaming' },
  { name: 'Apple TV+', type: 'streaming' },
  { name: 'Max', type: 'streaming' },
  { name: 'Paramount+', type: 'streaming' },
  { name: 'Peacock', type: 'streaming' },
  { name: 'YouTube TV', type: 'streaming' },
  { name: 'Over the Air', type: 'ota' }
];

interface RestoreSummaryItem {
  id: string;
  title: string;
  badge: {
    type: 'season' | 'episode';
    label: string;
    season?: number;
    seasonLabel?: string;
    count?: number;
  };
}

export default function SourceManager({ onClose }: { onClose: () => void }) {
  const { shows, sources, loading, addSource, updateSource, deleteSource, restore } = useLibrary();
  const toast = useToast();
  const [isAdding, setIsAdding] = useState(false);
  const [newSourceName, setNewSourceName] = useState('');
  const [newSourceType, setNewSourceType] = useState<'streaming' | 'ota'>('streaming');
  const [newNetworkName, setNewNetworkName] = useState('');
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [restoreSummary, setRestoreSummary] = useState<{ sourceName: string; shows: RestoreSummaryItem[] } | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const formRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (isAdding) {
      setTimeout(() => {
        inputRef.current?.focus();
        formRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
      }, 150);
    }
  }, [isAdding]);

  const handleAddSource = async (service?: { name: string; type: string }) => {
    const name = service?.name || newSourceName;
    const type = (service?.type || newSourceType) as 'streaming' | 'ota';

    if (!name.trim()) return;

    if (sources.some(s => s.name.toLowerCase() === name.trim().toLowerCase())) {
      toast.info(`"${name}" is already in your sources list.`);
      return;
    }

    const networkName = type === 'ota' ? newNetworkName : null;
    setIsAdding(false);
    setNewSourceName('');
    setNewNetworkName('');

    const created = await addSource({ name, type, isActive: 1, networkName });
    if (!created) {
      toast.error("Failed to add source. Try again.");
    }
  };

  const toggleSource = async (source: typeof sources[number]) => {
    const newStatus: 0 | 1 = source.isActive ? 0 : 1;
    const suspensionTimestamp = newStatus === 0 ? new Date().toISOString() : null;
    const currentSuspendedAt = source.suspendedAt || source.updatedAt || null;

    const pendingRestores = newStatus === 1
      ? shows
          .filter((show) => show.service?.toLowerCase() === source.name.toLowerCase() && show.isArchived === 1 && show.status === 'caught-up')
          .map((show) => ({ show, badge: getNewReleaseBadge(show) }))
          .filter(({ show, badge }) => badge && hasNewContentSince(show, currentSuspendedAt))
      : [];

    try {
      await updateSource(source.id, { isActive: newStatus, suspendedAt: suspensionTimestamp });
      if (newStatus === 1 && pendingRestores.length > 0) {
        await Promise.all(pendingRestores.map(({ show }) => restore(show)));
        setRestoreSummary({
          sourceName: source.name,
          shows: pendingRestores.map(({ show, badge }) => ({
            id: show.id,
            title: show.title,
            badge: {
              ...badge!,
              seasonLabel: badge!.type === 'season' && badge!.season != null
                ? getSeasonLabel(show.tmdbData, badge!.season)
                : undefined,
            },
          })),
        });
      }
    } catch (e) {
      toast.error("Unable to update source status. Try again.");
    }
  };

  const activeSources = sources.filter(s => s.isActive === 1);
  const suspendedSources = sources.filter(s => s.isActive === 0);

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
        title="Source Manager"
        subtitle="Manage content providers"
      />

      <div className="flex-1 overflow-y-auto space-y-12 pb-48">
        {/* Active Sources */}
        <section className="relative">
          <div className="sticky top-0 z-30 px-4 py-4 bg-zinc-50/95 dark:bg-zinc-950/95 backdrop-blur-sm border-b border-zinc-100 dark:border-zinc-900/50 mb-4 shadow-sm sm:shadow-none">
            <h2 className="text-[10px] uppercase tracking-[0.3em] text-zinc-400 font-black flex items-center justify-between">
              Active Sources
              <span className="bg-green-100 dark:bg-green-900/30 text-green-700 dark:text-green-400 px-2 py-0.5 rounded-full text-[9px]">{activeSources.length}</span>
            </h2>
          </div>
          
          <div className="px-4 space-y-2 relative">
            <AnimatePresence mode="popLayout" initial={false}>
              {loading && sources.length === 0 ? (
                <motion.div key="loading" className="py-8 text-center text-zinc-400">Loading...</motion.div>
              ) : activeSources.length === 0 ? (
                <motion.div 
                  key="empty-active"
                  initial={{ opacity: 0 }}
                  animate={{ opacity: 1 }}
                  className="py-12 px-6 text-center border-2 border-dashed border-zinc-200 dark:border-zinc-800 rounded-3xl"
                >
                  <p className="text-zinc-500 text-sm italic">No active sources configured.</p>
                </motion.div>
              ) : (
                activeSources.map(source => (
                  <motion.div 
                    key={source.id}
                    layout
                    initial={{ opacity: 0, scale: 0.98 }}
                    animate={{ opacity: 1, scale: 1 }}
                    exit={{ opacity: 0, scale: 0.98 }}
                    transition={{ type: "spring", bounce: 0.2, duration: 0.4 }}
                    className="flex items-center justify-between p-4 rounded-2xl border bg-white dark:bg-zinc-900 border-zinc-200 dark:border-zinc-800 shadow-sm"
                  >
                    <div className="flex items-center gap-3">
                      <div className={`p-2 rounded-xl ${source.type === 'streaming' ? 'bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600' : 'bg-amber-50 dark:bg-amber-900/30 text-amber-600'}`}>
                        {source.type === 'streaming' ? <Clapperboard size={18} /> : <Tv size={18} />}
                      </div>
                      <div>
                        <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight">{source.name}</h3>
                        {source.networkName && <p className="text-xs text-zinc-500">{source.networkName}</p>}
                      </div>
                    </div>
                    
                    <div className="flex items-center gap-1">
                      <button 
                        onClick={(e) => { e.stopPropagation(); toggleSource(source); }}
                        className="p-2.5 rounded-xl text-green-600 hover:bg-green-100 dark:hover:bg-green-900/30 transition-all active:scale-95"
                        title="Deactivate"
                      >
                        <Power size={18} />
                      </button>
                      <button 
                        onClick={(e) => { 
                          e.stopPropagation(); 
                          if (deletingId === source.id) {
                            deleteSource(source.id);
                            setDeletingId(null);
                          } else {
                            setDeletingId(source.id);
                            setTimeout(() => setDeletingId(null), 3000);
                          }
                        }}
                        className={cn(
                          "p-2.5 rounded-xl transition-all relative z-10 flex flex-col items-center",
                          deletingId === source.id
                            ? "bg-red-600 text-white min-w-[60px]"
                            : "text-zinc-400 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/30"
                        )}
                        title="Remove"
                      >
                        <Trash2 size={18} />
                        {deletingId === source.id && <span className="text-[7px] font-black uppercase mt-0.5">Delete</span>}
                      </button>
                    </div>
                  </motion.div>
                ))
              )}
            </AnimatePresence>
          </div>
        </section>

        {/* Suspended Sources */}
        {suspendedSources.length > 0 && (
          <section className="relative">
            <div className="sticky top-0 z-30 px-4 py-4 bg-zinc-50/95 dark:bg-zinc-950/95 backdrop-blur-sm border-b border-zinc-100 dark:border-zinc-900/50 mb-4">
              <h2 className="text-[10px] uppercase tracking-[0.3em] text-zinc-400 font-black flex items-center justify-between">
                Suspended Sources
                <span className="bg-zinc-100 dark:bg-zinc-900 text-zinc-500 px-2 py-0.5 rounded-full text-[9px]">{suspendedSources.length}</span>
              </h2>
            </div>
            
            <div className="px-4 space-y-2 relative">
              <AnimatePresence mode="popLayout" initial={false}>
                {suspendedSources.map(source => (
                  <motion.div 
                    key={source.id}
                    layout
                    initial={{ opacity: 0, scale: 0.98 }}
                    animate={{ opacity: 1, scale: 1 }}
                    exit={{ opacity: 0, scale: 0.98 }}
                    transition={{ type: "spring", bounce: 0.2, duration: 0.4 }}
                    className="flex items-center justify-between p-4 rounded-2xl border bg-zinc-100 dark:bg-zinc-900/50 border-zinc-200 dark:border-zinc-800 grayscale opacity-60"
                  >
                    <div className="flex items-center gap-3">
                      <div className="p-2 rounded-xl bg-zinc-200 dark:bg-zinc-800 text-zinc-500">
                        {source.type === 'streaming' ? <Clapperboard size={18} /> : <Tv size={18} />}
                      </div>
                      <div>
                        <h3 className="font-bold text-zinc-700 dark:text-zinc-300 leading-tight">{source.name}</h3>
                        {source.networkName && <p className="text-xs text-zinc-500">{source.networkName}</p>}
                      </div>
                    </div>
                    
                    <div className="flex items-center gap-1">
                      <button 
                        onClick={(e) => { e.stopPropagation(); toggleSource(source); }}
                        className="p-2.5 rounded-xl text-zinc-400 hover:text-zinc-600 hover:bg-zinc-200 dark:hover:bg-zinc-800 transition-all active:scale-95"
                        title="Activate"
                      >
                        <PowerOff size={18} />
                      </button>
                      <button 
                        onClick={(e) => { 
                          e.stopPropagation(); 
                          if (deletingId === source.id) {
                            deleteSource(source.id);
                            setDeletingId(null);
                          } else {
                            setDeletingId(source.id);
                            setTimeout(() => setDeletingId(null), 3000);
                          }
                        }}
                        className={cn(
                          "p-2.5 rounded-xl transition-all relative z-10 flex flex-col items-center",
                          deletingId === source.id
                            ? "bg-red-600 text-white min-w-[60px]"
                            : "text-zinc-400 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/30"
                        )}
                        title="Remove"
                      >
                        <Trash2 size={18} />
                        {deletingId === source.id && <span className="text-[7px] font-black uppercase mt-0.5">Delete</span>}
                      </button>
                    </div>
                  </motion.div>
                ))}
              </AnimatePresence>
            </div>
          </section>
        )}

        {/* Major Services Grid */}
        <section className="relative">
          <div className="sticky top-0 z-30 px-4 py-4 bg-zinc-50/95 dark:bg-zinc-950/95 backdrop-blur-sm border-b border-zinc-100 dark:border-zinc-900/50 mb-6">
            <h2 className="text-[10px] uppercase tracking-[0.3em] text-zinc-400 font-black">Popular Services</h2>
          </div>
          
          <div className="px-4 grid grid-cols-2 gap-3">
            {MAJOR_SERVICES.map(service => {
              const isAdded = sources.some(s => s.name === service.name);
              return (
                <button
                  key={service.name}
                  disabled={isAdded}
                  onClick={() => handleAddSource(service)}
                  className={`flex flex-col items-center justify-center p-4 rounded-2xl border transition-all ${
                    isAdded 
                      ? 'bg-zinc-50 dark:bg-zinc-900 border-zinc-100 dark:border-zinc-800 opacity-50' 
                      : 'bg-white dark:bg-zinc-900 border-zinc-200 dark:border-zinc-800 hover:border-indigo-400 active:scale-95'
                  }`}
                >
                  <div className="mb-2 text-zinc-400">
                    {service.type === 'streaming' ? <Clapperboard size={24} /> : <Tv size={24} />}
                  </div>
                  <span className="text-sm font-bold text-zinc-700 dark:text-zinc-300">{service.name}</span>
                  {isAdded && <Check size={12} className="mt-1 text-green-500" />}
                </button>
              );
            })}
          </div>
        </section>

        {/* Custom Input */}
        <section className="px-4 pb-12">
          <h2 className="text-[10px] uppercase tracking-[0.3em] text-zinc-400 font-black mb-4">Something Else?</h2>
          {!isAdding ? (
            <button 
              onClick={() => setIsAdding(true)}
              className="w-full p-4 border-2 border-dashed border-zinc-200 dark:border-zinc-800 rounded-3xl flex items-center justify-center gap-2 text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 hover:border-zinc-400 transition-all active:scale-[0.98]"
            >
              <Plus size={20} />
              <span className="font-bold text-sm">Add Custom Source</span>
            </button>
          ) : (
            <motion.div 
              ref={formRef}
              initial={{ opacity: 0, y: 10 }}
              animate={{ opacity: 1, y: 0 }}
              className="p-6 bg-white dark:bg-zinc-900 rounded-3xl border border-zinc-200 dark:border-zinc-800 shadow-xl space-y-4"
            >
              <div className="flex gap-2 p-1 bg-zinc-100 dark:bg-zinc-800 rounded-xl">
                <button 
                  onClick={() => setNewSourceType('streaming')}
                  className={`flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all ${newSourceType === 'streaming' ? 'bg-white dark:bg-zinc-700 shadow-sm text-indigo-600' : 'text-zinc-500'}`}
                >
                  Streaming
                </button>
                <button 
                  onClick={() => setNewSourceType('ota')}
                  className={`flex-1 py-2 px-3 rounded-lg text-xs font-bold transition-all ${newSourceType === 'ota' ? 'bg-white dark:bg-zinc-700 shadow-sm text-indigo-600' : 'text-zinc-500'}`}
                >
                  OTA / Local
                </button>
              </div>

              <div className="space-y-4">
                <div>
                  <label className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block">Service Name</label>
                  <input
                    ref={inputRef}
                    type="text"
                    value={newSourceName}
                    onChange={(e) => setNewSourceName(e.target.value)}
                    placeholder="e.g. Plex, Criterion..."
                    className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                  />
                </div>

                {newSourceType === 'ota' && (
                  <div>
                    <label className="text-[10px] uppercase tracking-wider text-zinc-400 font-bold mb-1.5 block">Network (Optional)</label>
                    <input
                      type="text"
                      value={newNetworkName}
                      onChange={(e) => setNewNetworkName(e.target.value)}
                      placeholder="e.g. CBS, ABC..."
                      className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-950 border border-zinc-100 dark:border-zinc-900 rounded-xl focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all"
                    />
                  </div>
                )}
              </div>

              <div className="flex gap-2 pt-2">
                <button 
                  onClick={() => setIsAdding(false)}
                  className="flex-1 px-4 py-3 rounded-xl border border-zinc-200 dark:border-zinc-800 text-zinc-600 font-bold hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
                >
                  Cancel
                </button>
                <button 
                  onClick={() => handleAddSource()}
                  disabled={!newSourceName.trim()}
                  className="flex-1 px-4 py-3 rounded-xl bg-indigo-600 text-white font-bold hover:bg-indigo-700 disabled:opacity-50 disabled:hover:bg-indigo-600 transition-colors shadow-lg shadow-indigo-500/20"
                >
                  Save Source
                </button>
              </div>
            </motion.div>
          )}
        </section>
      </div>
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
                    <p className="text-xs uppercase tracking-[0.35em] text-zinc-500 font-black">Source Reactivated</p>
                    <h2 className="mt-3 text-lg font-bold text-zinc-900 dark:text-zinc-100">{restoreSummary.sourceName} is available again</h2>
                    <p className="mt-2 text-sm text-zinc-600 dark:text-zinc-400">We restored {restoreSummary.shows.length} completed show{restoreSummary.shows.length === 1 ? '' : 's'} because new episodes aired while the source was suspended.</p>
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
                  <div key={item.id} className="flex items-center justify-between gap-4 rounded-3xl border border-zinc-200 dark:border-zinc-800 bg-zinc-50 dark:bg-zinc-900 p-4">
                    <div>
                      <p className="font-semibold text-zinc-900 dark:text-zinc-100">{item.title}</p>
                      <p className="text-[11px] text-zinc-500 dark:text-zinc-400 mt-1">Restored to active tracking</p>
                    </div>
                    <span className="text-[10px] font-bold uppercase tracking-[0.35em] px-3 py-1 rounded-full bg-emerald-100 text-emerald-700 dark:bg-emerald-900/30 dark:text-emerald-300">
                      {item.badge.type === 'season' ? `New Season${item.badge.seasonLabel ? ` ${item.badge.seasonLabel}` : ''}` : `New Episodes${item.badge.count ? ` +${item.badge.count}` : ''}`}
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
