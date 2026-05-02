import React, { useState, useEffect, useCallback } from 'react';
import { useAuth } from '../lib/AuthContext';
import { api } from '../lib/api';
import { Plus, MessageSquare, Trash2, User, Download, Users, Check, Star } from 'lucide-react';
import { motion, AnimatePresence } from 'motion/react';
import { cn } from '../lib/utils';
import { ContactSheet } from './ContactSheet';
import ProfileButton from './ProfileButton';
import PageHeader from './PageHeader';

function RecCard({ rec, userShows = [], onDelete, onAccept }: { key?: React.Key, rec: any, userShows?: any[], onDelete: (id: string) => void | Promise<void>, onAccept: (id: string) => void | Promise<void> }) {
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
              <span className="truncate">{rec.service}</span>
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

export default function RecList() {
  const { activeProfile } = useAuth();
  const [recs, setRecs] = useState<any[]>([]);
  const [shows, setShows] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [isAdding, setIsAdding] = useState(false);
  const [isImporting, setIsImporting] = useState(false);
  const [importPayload, setImportPayload] = useState('');
  const [showContacts, setShowContacts] = useState(false);
  const [newRec, setNewRec] = useState({ title: '', recommender: '', notes: '', service: '' });
  const [deletingId, setDeletingId] = useState<string | null>(null);

  const fetchRecsAndShows = useCallback(async () => {
    if (!activeProfile) return;
    try {
      const [recsData, showsData] = await Promise.all([
        api.getRecommendations(),
        api.getShows()
      ]);
      
      if (Array.isArray(recsData)) {
        setRecs(recsData);
      } else {
        console.error("Recommendations API returned non-array data:", recsData);
        setRecs([]);
      }
      
      if (Array.isArray(showsData)) {
        setShows(showsData);
      } else {
        setShows([]);
      }
    } catch (error) {
      console.error(error);
      setRecs([]);
      setShows([]);
    } finally {
      setLoading(false);
    }
  }, [activeProfile]);

  useEffect(() => {
    fetchRecsAndShows();
    
    const handleForceRefresh = () => fetchRecsAndShows();
    window.addEventListener('mytv-force-refresh-data', handleForceRefresh);
    return () => window.removeEventListener('mytv-force-refresh-data', handleForceRefresh);
  }, [fetchRecsAndShows]);

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeProfile || !newRec.title) return;

    try {
      await api.addRecommendation(newRec);
      setNewRec({ title: '', recommender: '', notes: '', service: '' });
      setIsAdding(false);
      fetchRecsAndShows();
    } catch (error) {
      console.error(error);
    }
  };

  const handleImport = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!importPayload.trim()) return;
    try {
      const mySecret = localStorage.getItem(`mytv_secret_${activeProfile?.id}`) || '';
      const res = await api.importShareBundle(importPayload.trim(), mySecret);
      alert(`Imported ${res.count} shows from ${res.from}!`);
      setImportPayload('');
      setIsImporting(false);
      fetchRecsAndShows();
    } catch (e) {
      alert(e instanceof Error ? e.message : "Import failed");
    }
  };

  const deleteRec = async (id: string) => {
    try {
      await api.deleteRecommendation(id);
      fetchRecsAndShows();
    } catch (error) {
      console.error(error);
      alert("Failed to delete recommendation.");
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
              onClick={() => {
                setIsImporting(true);
                setIsAdding(false);
              }}
              className="p-1.5 bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 rounded-lg hover:bg-indigo-100"
              title="Import Recommendations"
            >
              <Download size={18} />
            </button>
            <button 
              onClick={() => {
                setIsAdding(!isAdding);
                setIsImporting(false);
              }}
              className="p-1.5 bg-indigo-600 text-white rounded-lg hover:bg-indigo-700 shadow-sm"
              title={isAdding ? "Cancel" : "Add Recommendation"}
            >
              {isAdding ? <Trash2 size={18} className="rotate-45" /> : <Plus size={18} />}
            </button>
          </>
        }
      />

      <AnimatePresence mode="wait">
        {isAdding && (
          <motion.form 
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            onSubmit={handleAdd}
            className="mb-8 overflow-hidden bg-zinc-50 dark:bg-zinc-800/80 rounded-2xl p-4 border border-zinc-200 dark:border-zinc-700 space-y-3"
          >
            <input 
              required
              placeholder="Show Title"
              className="w-full bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
              value={newRec.title}
              onChange={e => setNewRec({...newRec, title: e.target.value})}
            />
            <div className="flex gap-2">
              <input 
                placeholder="Recommended by"
                className="flex-1 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.recommender}
                onChange={e => setNewRec({...newRec, recommender: e.target.value})}
              />
              <input 
                placeholder="Service (optional)"
                className="flex-1 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.service}
                onChange={e => setNewRec({...newRec, service: e.target.value})}
              />
            </div>
            <textarea 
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
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            onSubmit={handleImport}
            className="mb-8 overflow-hidden bg-indigo-50 dark:bg-indigo-950/20 rounded-2xl p-4 border border-indigo-100 dark:border-indigo-900/50 space-y-3"
          >
            <div className="flex justify-between items-center mb-1">
              <h3 className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase tracking-widest">Paste recommendation message</h3>
              <button type="button" onClick={() => setIsImporting(false)} className="text-[10px] font-bold text-zinc-400 uppercase">Cancel</button>
            </div>
            <textarea 
              autoFocus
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
          </motion.form>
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
                try {
                  await api.acceptRecommendation(id);
                  fetchRecsAndShows();
                } catch (e) {
                  console.error(e);
                  alert("Failed to accept recommendation");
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

      <ContactSheet isOpen={showContacts} onClose={() => setShowContacts(false)} />
    </div>
  );
}
