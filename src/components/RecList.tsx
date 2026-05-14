/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect, useCallback, useRef } from 'react';
import { useAuth } from '../lib/AuthContext';
import { useLibrary } from '../lib/LibraryContext';
import { useToast } from '../lib/ToastContext';
import { api } from '../lib/api';
import { Plus, MessageSquare, Trash2, User, Download, Upload, Users, Check, Star, Info, ClipboardPaste } from 'lucide-react';
import { motion, AnimatePresence } from 'motion/react';
import { cn } from '../lib/utils';
import { ContactSheet } from './ContactSheet';
import { ShareModal } from './ShareModal';
import Portal from './Portal';
import ProfileButton from './ProfileButton';
import PageHeader from './PageHeader';
import { parseImportBundle } from '../lib/bundleUtils';
import { getDisplaySourceName } from '../lib/sourceGraph';

function RecCard({ rec, userShows = [], onDelete, onAccept }: { key?: React.Key, rec: any, userShows?: any[], onDelete: (id: string) => void | Promise<void>, onAccept: (id: string) => void | Promise<void> }) {
  const { sources } = useLibrary();
  const [details, setDetails] = useState<any>(null);
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [isAccepting, setIsAccepting] = useState(false);

  const existingShow = userShows.find(s => 
    (s.tmdbId && rec.tmdbId && s.tmdbId === rec.tmdbId) ||
    (s.title && rec.title && s.title.toLowerCase() === rec.title.toLowerCase())
  );

  const isArchived = existingShow?.isArchived === 1;
  const duplicateBadge = existingShow ? (isArchived ? 'Already Watched' : 'Already Watching') : null;

  useEffect(() => {
    if (rec.tmdbId) {
      api.getShowDetails(rec.tmdbId).then(data => {
        setDetails(data);
      }).catch(() => {});
    }
  }, [rec.tmdbId]);

  return (
    <div className="relative overflow-hidden group bg-white dark:bg-zinc-900 rounded-2xl border border-zinc-100 dark:border-zinc-800 flex gap-4 p-3">
      <div className="w-16 h-24 bg-zinc-100 dark:bg-zinc-800 rounded-lg overflow-hidden shrink-0 flex items-center justify-center">
        {rec.posterUrl ? (
          <img src={rec.posterUrl} className="w-full h-full object-cover" referrerPolicy="no-referrer" />
        ) : (
          <MessageSquare className="text-zinc-300" size={24} />
        )}
      </div>
      
      <div className="flex-1 min-w-0 flex flex-col justify-center">
        <div className="flex justify-between items-start">
          <div className="flex flex-col truncate pr-2">
            <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight truncate">{rec.title}</h3>
            {duplicateBadge && (
              <span className="inline-block mt-1 px-1.5 py-0.5 bg-zinc-100 dark:bg-zinc-800 text-zinc-500 text-[9px] font-bold uppercase tracking-widest rounded-md w-fit">
                {duplicateBadge}
              </span>
            )}
          </div>
          <div className="flex gap-1 ml-auto shrink-0">
            {!duplicateBadge && (
              <button 
                disabled={isAccepting}
                onClick={async () => {
                  setIsAccepting(true);
                  await onAccept(rec.id);
                }}
                className="flex items-center justify-center p-1.5 rounded-lg transition-all text-indigo-400 hover:text-indigo-600 dark:hover:text-indigo-300 bg-indigo-50 dark:bg-indigo-900/30"
                title="Accept & Watch Now"
              >
                <Check size={14} />
              </button>
            )}
            <button 
              onClick={() => {
                if (deletingId === rec.id) {
                  onDelete(rec.id);
                  setDeletingId(null);
                } else {
                  setDeletingId(rec.id);
                  setTimeout(() => setDeletingId(null), 3000);
                }
              }}
              className={cn(
                "flex items-center justify-center rounded-lg transition-all duration-300",
                deletingId === rec.id 
                  ? "bg-red-600 text-white min-w-[60px] flex-col py-1" 
                  : "p-1.5 text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/30"
              )}
            >
              <Trash2 size={deletingId === rec.id ? 16 : 14} />
              {deletingId === rec.id && <span className="text-[7px] font-black uppercase mt-0.5">Confirm</span>}
            </button>
          </div>
        </div>
        
        <div className="flex items-center gap-1.5 mt-0.5 text-[10px] text-indigo-600 dark:text-indigo-400 font-black uppercase tracking-tighter">
          {rec.service && (
            <>
              <span className="truncate">{getDisplaySourceName(rec.service, sources)}</span>
              <span className="text-zinc-300 mx-0.5">•</span>
            </>
          )}
          <User size={10} />
          <span className="truncate">{rec.recommender || 'Anonymous'}</span>
        </div>

        {details && (
          <div className="flex items-center gap-2 mt-1 text-[10px] font-medium text-zinc-500 dark:text-zinc-400">
            {details.year !== 'Unknown' && <span>{details.year}</span>}
            {details.seasonsCount && (
              <>
                <span className="text-zinc-300">•</span>
                <span>{details.seasonsCount} Season{details.seasonsCount !== 1 ? 's' : ''}</span>
              </>
            )}
            {details.rating && (
              <>
                <span className="text-zinc-300">•</span>
                <span className="flex items-center gap-0.5 mt-[1px]">
                  <Star size={9} className="fill-yellow-400 text-yellow-400" />
                  {details.rating}%
                </span>
              </>
            )}
          </div>
        )}
        
        {rec.notes && (
          <p className="mt-1 text-[11px] text-zinc-500 dark:text-zinc-400 line-clamp-2 italic leading-relaxed">
            "{rec.notes}"
          </p>
        )}
      </div>
    </div>
  );
}

export default function RecList({ onPendingCountChange }: { onPendingCountChange?: (count: number) => void }) {
  const { activeProfile } = useAuth();
  const { shows, refetch: refetchLibrary } = useLibrary();
  const toast = useToast();
  const [recs, setRecs] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [isAdding, setIsAdding] = useState(false);
  const [isImporting, setIsImporting] = useState(false);
  const [showShareModal, setShowShareModal] = useState(false);
  const [importPayload, setImportPayload] = useState('');
  const [importError, setImportError] = useState<string | null>(null);
  const [importSuccess, setImportSuccess] = useState<string | null>(null);
  const [showContacts, setShowContacts] = useState(false);
  const [contactAddContext, setContactAddContext] = useState<{name: string, profileId: string, secret?: string} | undefined>(undefined);
  const [newRec, setNewRec] = useState({ title: '', recommender: '', notes: '', service: '' });
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [contacts, setContacts] = useState<any[] | null>(null);
  const [suggestions, setSuggestions] = useState<any[]>([]);
  const [showSuggestions, setShowSuggestions] = useState(false);
  const [pendingRecommendationsCount, setPendingRecommendationsCount] = useState(0);
  const [pendingRecommendations, setPendingRecommendations] = useState<any[]>([]);
  const [loadingInbox, setLoadingInbox] = useState(false);
  const [showManualPaste, setShowManualPaste] = useState(false);
  const disableSuggestions = useRef(false);

  // Clipboard read needs the API plus a secure context. On HTTP-only
  // hostnames (e.g. mytv.local over plain HTTP) it'll be undefined,
  // and we fall back to the textarea automatically.
  const clipboardReadSupported =
    typeof navigator !== 'undefined' &&
    !!navigator.clipboard?.readText &&
    (typeof window === 'undefined' || window.isSecureContext);

  useEffect(() => {
    const timer = setTimeout(async () => {
      if (disableSuggestions.current) return;
      if (newRec.title.trim().length >= 3 && isAdding) {
        try {
          const data = await api.searchSuggestions(newRec.title);
          setSuggestions(data.results || []);
          setShowSuggestions(true);
        } catch (error) {
          console.error("Suggestion fetch failed", error);
        }
      } else {
        setSuggestions([]);
        setShowSuggestions(false);
      }
    }, 400);

    return () => clearTimeout(timer);
  }, [newRec.title, isAdding]);

  // Recommendations and contacts are not managed by LibraryContext
  // (they're a separate domain). Shows come from the context, but
  // this component still owns the recs + contacts fetch and its own
  // force-refresh subscription so offline-queued mutations on those
  // tables surface here when the queue flushes.
  const fetchRecsAndContacts = useCallback(async () => {
    if (!activeProfile) return;
    try {
      const [recsData, contactsData] = await Promise.all([
        api.getRecommendations(),
        api.getContacts(),
      ]);

      if (Array.isArray(recsData)) {
        setRecs(recsData);
      } else {
        console.error("Recommendations API returned non-array data:", recsData);
        setRecs([]);
      }

      if (Array.isArray(contactsData)) {
        setContacts(contactsData);
      } else {
        setContacts([]);
      }
    } catch (error) {
      console.error(error);
      setRecs([]);
      setContacts([]);
    } finally {
      setLoading(false);
    }
  }, [activeProfile]);

  const fetchPendingCount = async () => {
    try {
      const pending = await api.getPendingRecommendations();
      setPendingRecommendations(pending);
      setPendingRecommendationsCount(pending.length);
      onPendingCountChange?.(pending.length);
    } catch (e) {
      // Ignore errors, just don't show badge
      setPendingRecommendations([]);
      setPendingRecommendationsCount(0);
      onPendingCountChange?.(0);
    }
  };

  useEffect(() => {
    fetchRecsAndContacts();
    fetchPendingCount();

    const handleForceRefresh = () => {
      fetchRecsAndContacts();
      fetchPendingCount();
    };
    window.addEventListener('mytv-force-refresh-data', handleForceRefresh);
    return () => window.removeEventListener('mytv-force-refresh-data', handleForceRefresh);
  }, [fetchRecsAndContacts]);

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeProfile || !newRec.title) return;

    try {
      await api.addRecommendation(newRec);
      setNewRec({ title: '', recommender: '', notes: '', service: '' });
      disableSuggestions.current = false;
      setIsAdding(false);
      fetchRecsAndContacts();
    } catch (error) {
      console.error(error);
    }
  };

  const runImport = async (rawPayload: string) => {
    const payload = rawPayload.trim();
    if (!payload) return;
    setImportError(null);
    setImportSuccess(null);
    try {
      const parsedData = parseImportBundle(payload);
      if (!parsedData) {
        setImportError("Invalid format. Paste a valid MyTV bundle.");
        return;
      }

      if (parsedData.type === 'mytv-friend-invite') {
         setContactAddContext({
            name: parsedData.name || '',
            profileId: parsedData.profileId || '',
            secret: parsedData.secret || ''
         });
         setImportPayload('');
         setIsImporting(false);
         setShowContacts(true);
         return;
      } else if (parsedData.type === 'mytv-backup-shows' || parsedData.type === 'mytv-backup-all') {
         setImportError("This is a backup file. To import backups, please go to Settings > Manage Data.");
         return;
      }

      // Assume recommendation bundle
      const mySecret = localStorage.getItem(`mytv_secret_${activeProfile?.id}`) || '';
      const payloadToImport = parsedData.v === 1 ? parsedData : payload;

      try {
         const res = await api.importShareBundle(payloadToImport, mySecret, true);
         if (res.offline) {
             setImportError("Network is slow or offline. Could not analyze bundle.");
             return;
         }
         if (res.preview) {
             let msgParts = [];
             if ((res.newCount ?? 0) > 0) msgParts.push(`${res.newCount} new`);
             if ((res.duplicateCount ?? 0) > 0) msgParts.push(`${res.duplicateCount} duplicate`);
             let typeStr = msgParts.join(' and ') + " recommendations";
             if (msgParts.length === 0) typeStr = "0 new recommendations";
             const msg = `${typeStr} from ${res.from || 'a friend'}.\n\nImport now?`;

             if (window.confirm(msg)) {
               const finalRes = await api.importShareBundle(payloadToImport, mySecret, false);
               setImportSuccess(`Imported ${finalRes.count || 0} show${finalRes.count === 1 ? '' : 's'} from ${finalRes.from || 'friend'}!`);
               setImportPayload('');
               setTimeout(() => { setIsImporting(false); setImportSuccess(null); }, 2000);
               fetchRecsAndContacts();
             }
         } else {
             setImportError("Failed to analyze bundle.");
         }
      } catch (e: any) {
         if (e.message && e.message.includes('Friend ID not recognized') || e.unrecognizedProfileId) {
             const friendName = e.senderName || parsedData.senderName || 'Anonymous';
             const wantToAdd = window.confirm(`This recommendation is from an unrecognized friend (${friendName}). Would you like to add them to your Friend Network now? After adding them, you can click Import again.`);
             if (wantToAdd) {
                 setContactAddContext({
                     name: friendName,
                     profileId: e.unrecognizedProfileId || parsedData.senderId || ''
                 });
                 setShowContacts(true);
             }
         } else {
             setImportError(e.message || "Import failed");
         }
      }
    } catch (e: any) {
        setImportError(e.message || "Import failed");
    }
  };

  const handleImport = async (e: React.FormEvent) => {
    e.preventDefault();
    await runImport(importPayload);
  };

  const handlePasteFromClipboard = async () => {
    setImportError(null);
    try {
      const text = await navigator.clipboard.readText();
      if (!text.trim()) {
        setImportError("Clipboard is empty. Copy a recommendation message and try again.");
        return;
      }
      setImportPayload(text);
      await runImport(text);
    } catch (e: any) {
      // Permission denied / Safari refuses without explicit gesture / browser without API
      setImportError("Couldn't read the clipboard. Use the manual paste box below.");
      setShowManualPaste(true);
    }
  };

  const deleteRec = async (id: string) => {
    try {
      await api.deleteRecommendation(id);
      fetchRecsAndContacts();
    } catch (error) {
      console.error(error);
      toast.error("Failed to delete recommendation.");
    }
  };

  const handleAcceptPending = async (id: string) => {
    try {
      const result = await api.acceptPendingRecommendation(id);
      toast.success(`Accepted ${result.importedCount} recommendation${result.importedCount === 1 ? '' : 's'}!`);
      fetchPendingCount();
      fetchRecsAndContacts();
      refetchLibrary();
    } catch (e: any) {
      toast.error("Failed to accept: " + e.message);
    }
  };

  const handleDeclinePending = async (id: string) => {
    try {
      await api.declinePendingRecommendation(id);
      toast.success("Declined recommendation");
      fetchPendingCount();
    } catch (e: any) {
      toast.error("Failed to decline: " + e.message);
    }
  };

  if (loading) return <div className="flex justify-center p-12 text-zinc-400">Loading recommendations...</div>;

  return (
    <div className="p-4 pb-24">
      <PageHeader 
        title="Recommendations"
        subtitle="What friends are watching"
        rightContent={
          <>
            <button 
              onClick={() => setShowContacts(true)}
              className="p-1.5 bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-400 rounded-lg hover:bg-zinc-200"
              title="Friend Network"
            >
              <Users size={18} />
            </button>
            <button 
              onClick={() => setShowShareModal(true)}
              className="p-1.5 bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 rounded-lg hover:bg-indigo-100"
              title="Share Recommendations"
            >
              <Upload size={18} />
            </button>
            <button 
              onClick={() => {
                setIsImporting(true);
                setIsAdding(false);
              }}
              className="p-1.5 bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 rounded-lg hover:bg-indigo-100 relative"
              title="Import Recommendations"
            >
              <Download size={18} />
              {pendingRecommendationsCount > 0 && (
                <div className="absolute -top-1 -right-1 w-5 h-5 bg-red-500 text-white text-[10px] rounded-full flex items-center justify-center font-bold">
                  {pendingRecommendationsCount}
                </div>
              )}
            </button>
            <button 
              onClick={() => {
                if (isAdding) {
                  setNewRec({ title: '', recommender: '', notes: '', service: '' });
                  disableSuggestions.current = false;
                }
                setIsAdding(!isAdding);
                setIsImporting(false);
              }}
              className={cn("p-1.5 rounded-lg transition-colors shadow-sm", isAdding ? "bg-indigo-600 text-white hover:bg-indigo-700" : "bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 hover:bg-indigo-100")}
              title={isAdding ? "Cancel" : "Add Recommendation"}
            >
              {isAdding ? <Trash2 size={18} className="rotate-45" /> : <Plus size={18} />}
            </button>
          </>
        }
      />

      <AnimatePresence>
        {isAdding && (
          <motion.form
            key="add-rec-form"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            onSubmit={handleAdd}
            className="mb-8 overflow-visible bg-zinc-50 dark:bg-zinc-800/80 rounded-2xl p-4 border border-zinc-200 dark:border-zinc-700 space-y-3"
          >
            <div className="relative z-20">
              <input
                id="rec-title"
                name="rec-title"
                aria-label="Show title"
                required
                placeholder="Show Title"
                className="w-full bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.title}
                onChange={e => {
                  disableSuggestions.current = false;
                  setNewRec({...newRec, title: e.target.value});
                }}
                onFocus={() => {
                  if (newRec.title.trim().length >= 3 && !disableSuggestions.current) setShowSuggestions(true);
                }}
                onBlur={() => setTimeout(() => setShowSuggestions(false), 200)}
              />
              <AnimatePresence>
                {showSuggestions && suggestions.length > 0 && (
                  <motion.div 
                    initial={{ opacity: 0, height: 0 }}
                    animate={{ opacity: 1, height: 'auto' }}
                    exit={{ opacity: 0, height: 0 }}
                    className="absolute top-full left-0 right-0 z-[60] mt-2 bg-white dark:bg-zinc-800 rounded-2xl shadow-xl border border-zinc-100 dark:border-zinc-700 overflow-hidden"
                    onMouseDown={(e) => e.preventDefault()}
                  >
                    <div className="max-h-[220px] overflow-y-auto">
                      {suggestions.slice(0, 5).map((s) => (
                        <button
                          key={s.tmdbId}
                          type="button"
                          onClick={() => {
                             disableSuggestions.current = true;
                             setNewRec({...newRec, title: s.title});
                             setShowSuggestions(false);
                          }}
                          className="w-full flex items-center gap-3 p-3 transition-colors text-left hover:bg-zinc-50 dark:hover:bg-zinc-700/50 cursor-pointer border-b border-zinc-50 dark:border-zinc-700 last:border-0"
                        >
                          <div className="w-8 h-12 bg-zinc-100 dark:bg-zinc-700 rounded overflow-hidden flex-shrink-0">
                            {s.posterUrl && <img src={s.posterUrl} className="w-full h-full object-cover" referrerPolicy="no-referrer" />}
                          </div>
                          <div className="flex-1 min-w-0">
                            <p className="font-bold text-zinc-900 dark:text-zinc-100 truncate text-sm">
                              {s.title}
                            </p>
                            <p className="text-[10px] text-zinc-500 font-medium">{s.year}</p>
                          </div>
                        </button>
                      ))}
                    </div>
                  </motion.div>
                )}
              </AnimatePresence>
            </div>
            <div className="flex gap-2">
              <input
                id="rec-recommender"
                name="rec-recommender"
                aria-label="Recommended by"
                placeholder="Recommended by"
                list="recommenders-list"
                className="flex-1 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base flex-min focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.recommender}
                onChange={e => setNewRec({...newRec, recommender: e.target.value})}
              />
              <datalist id="recommenders-list">
                {contacts?.map(c => (
                  <option key={c.id} value={c.name} />
                ))}
              </datalist>
              <input
                id="rec-service"
                name="rec-service"
                aria-label="Streaming service (optional)"
                placeholder="Service (optional)"
                className="flex-1 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.service}
                onChange={e => setNewRec({...newRec, service: e.target.value})}
              />
            </div>
            <textarea
              id="rec-notes"
              name="rec-notes"
              aria-label="Notes"
              placeholder="Notes..."
              className="w-full bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base sm:text-sm focus:ring-2 focus:ring-indigo-500 outline-none h-20 resize-none"
              value={newRec.notes}
              onChange={e => setNewRec({...newRec, notes: e.target.value})}
            />
            <button 
              type="submit"
              className="w-full bg-indigo-600 text-white py-2.5 rounded-xl text-sm font-bold shadow-md hover:bg-indigo-700 transition-colors"
            >
              Save Recommendation
            </button>
          </motion.form>
        )}

        {isImporting && (
          <motion.form
            key="import-rec-form"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            onSubmit={handleImport}
            className="mb-8 overflow-hidden bg-indigo-50 dark:bg-indigo-950/20 rounded-2xl p-4 border border-indigo-100 dark:border-indigo-900/50 space-y-3"
          >
            {importError && (
              <div className="bg-red-50 dark:bg-red-950/30 text-red-600 dark:text-red-400 p-3 rounded-xl text-xs font-medium border border-red-200 dark:border-red-900/50 flex items-start gap-2">
                <Info size={14} className="mt-0.5 shrink-0" />
                <p>{importError}</p>
              </div>
            )}
            
            {importSuccess && (
              <div className="bg-green-50 dark:bg-green-950/30 text-green-600 dark:text-green-400 p-3 rounded-xl text-xs font-medium border border-green-200 dark:border-green-900/50 flex items-start gap-2">
                <Check size={14} className="mt-0.5 shrink-0" />
                <p>{importSuccess}</p>
              </div>
            )}

            <div className="flex justify-between items-center mb-1">
              <h3 className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase tracking-widest">Import recommendation</h3>
              <button type="button" onClick={() => { setIsImporting(false); setShowManualPaste(false); }} className="text-[10px] font-bold text-zinc-400 uppercase">Cancel</button>
            </div>

            {clipboardReadSupported && (
              <button
                type="button"
                onClick={handlePasteFromClipboard}
                className="w-full bg-indigo-600 text-white py-3 rounded-xl text-xs font-black uppercase tracking-widest shadow-md hover:bg-indigo-700 transition-colors flex items-center justify-center gap-2"
              >
                <ClipboardPaste size={14} />
                Paste from Clipboard
              </button>
            )}

            {(showManualPaste || !clipboardReadSupported) ? (
              <>
                <textarea
                  id="rec-import-payload"
                  name="rec-import-payload"
                  aria-label="Recommendation bundle to import"
                  required
                  placeholder="Paste the code your friend sent you here..."
                  className="w-full bg-white dark:bg-zinc-900 border border-indigo-100 dark:border-indigo-900/50 rounded-xl px-4 py-3 text-base sm:text-xs font-mono focus:ring-2 focus:ring-indigo-500 outline-none h-24"
                  value={importPayload}
                  onChange={e => setImportPayload(e.target.value)}
                />
                <button
                  type="submit"
                  className="w-full bg-indigo-600 text-white py-3 rounded-xl text-xs font-black uppercase tracking-widest shadow-md hover:bg-indigo-700 transition-colors"
                >
                  Import Now
                </button>
              </>
            ) : (
              <button
                type="button"
                onClick={() => setShowManualPaste(true)}
                className="w-full text-[10px] font-bold text-indigo-500 dark:text-indigo-400 uppercase tracking-widest py-1 hover:text-indigo-700"
              >
                Or paste manually
              </button>
            )}
          </motion.form>
        )}

        {isImporting && pendingRecommendations.length > 0 && (
          <motion.div
            key="pending-recs-panel"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            className="mb-8 overflow-hidden bg-green-50 dark:bg-green-950/20 rounded-2xl p-4 border border-green-100 dark:border-green-900/50"
          >
            <div className="flex justify-between items-center mb-3">
              <h3 className="text-[10px] font-black text-green-600 dark:text-green-400 uppercase tracking-widest flex items-center gap-2">
                <Users size={12} />
                Local Recommendations ({pendingRecommendations.length})
              </h3>
            </div>
            
            <div className="space-y-3 max-h-64 overflow-y-auto">
              {pendingRecommendations.map((pending) => (
                <div key={pending.id} className="bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 rounded-xl p-3">
                  <div className="flex items-start justify-between mb-2">
                    <div>
                      <h4 className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                        From {pending.senderName}
                      </h4>
                      <p className="text-xs text-zinc-500">
                        {new Date(pending.sentAt).toLocaleDateString()}
                      </p>
                    </div>
                  </div>
                  
                  <div className="flex flex-wrap gap-2 mb-3">
                    {pending.shows.slice(0, 2).map((show: any) => (
                      <div key={show.id} className="flex items-center gap-2 bg-zinc-50 dark:bg-zinc-800 rounded-lg px-2 py-1">
                        {show.posterUrl && (
                          <img src={show.posterUrl} alt={show.title} className="w-6 h-8 rounded object-cover" />
                        )}
                        <div className="text-xs">
                          <div className="font-medium text-zinc-900 dark:text-zinc-100">{show.title}</div>
                        </div>
                      </div>
                    ))}
                    {pending.shows.length > 2 && (
                      <div className="flex items-center justify-center bg-zinc-50 dark:bg-zinc-800 rounded-lg px-2 py-1 text-xs text-zinc-500">
                        +{pending.shows.length - 2} more
                      </div>
                    )}
                  </div>

                  <div className="flex gap-2">
                    <button
                      onClick={() => handleAcceptPending(pending.id)}
                      className="flex-1 bg-green-600 hover:bg-green-700 text-white py-2 px-3 rounded-lg font-bold text-xs transition-colors"
                    >
                      Accept
                    </button>
                    <button
                      onClick={() => handleDeclinePending(pending.id)}
                      className="flex-1 bg-zinc-200 dark:bg-zinc-700 hover:bg-zinc-300 dark:hover:bg-zinc-600 text-zinc-700 dark:text-zinc-300 py-2 px-3 rounded-lg font-bold text-xs transition-colors"
                    >
                      Decline
                    </button>
                  </div>
                </div>
              ))}
            </div>
          </motion.div>
        )}
      </AnimatePresence>

      <div className="space-y-4">
        {recs.length > 0 ? (
          recs.map((rec) => (
            <RecCard 
              key={rec.id} 
              rec={rec} 
              userShows={shows}
              onDelete={deleteRec}
              onAccept={async (id) => {
                // Snapshot the rec so the undo can re-create it if the user changes their mind.
                const snapshot = recs.find((r) => r.id === id);
                try {
                  const result = await api.acceptRecommendation(id);
                  fetchRecsAndContacts();
                  refetchLibrary();
                  if (snapshot) {
                    toast.undo(`Accepted: ${snapshot.title}`, async () => {
                      try {
                        await api.deleteShow(result.showId);
                        await api.addRecommendation({
                          title: snapshot.title,
                          recommender: snapshot.recommender,
                          notes: snapshot.notes,
                          service: snapshot.service,
                          tmdbId: snapshot.tmdbId,
                          posterUrl: snapshot.posterUrl,
                        });
                        fetchRecsAndContacts();
                        refetchLibrary();
                      } catch (undoErr) {
                        console.error('Undo accept failed', undoErr);
                        toast.error('Could not undo. Recommendation may need to be re-added manually.');
                      }
                    });
                  }
                } catch (e) {
                  console.error(e);
                  toast.error("Failed to accept recommendation");
                }
              }}
            />
          ))
        ) : (
          <div className="text-center py-20 px-6">
            <div className="w-20 h-20 bg-indigo-50 dark:bg-indigo-900/20 rounded-full flex items-center justify-center mx-auto mb-6">
              <Users className="text-indigo-200" size={40} />
            </div>
            <h3 className="text-sm font-black text-zinc-400 uppercase tracking-widest mb-2">No recommendations</h3>
            <p className="text-xs text-zinc-500 italic max-w-[200px] mx-auto leading-relaxed">Connect with friends and swap codes to fill this space!</p>
          </div>
        )}
      </div>

      <ContactSheet isOpen={showContacts} initialAddContext={contactAddContext} onClose={() => {
        setShowContacts(false);
        setContactAddContext(undefined);
        fetchRecsAndContacts();
      }} />
      
      <AnimatePresence>
        {showShareModal && (
          <Portal>
            <ShareModal 
              isOpen={showShareModal} 
              onClose={() => setShowShareModal(false)} 
              initialShowIds={[]}
            />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}
