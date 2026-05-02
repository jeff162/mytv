// --- Home Screen Coordination ---
// This is the main "triage" view for the user's active library.
// Shows are bucketed into three states based on progress and TMDB air dates:
// 1. New Releases: Shows that are archived, suspended, or "caught-up", but
//    TMDB indicates a newer episode is now available. We require explicit dismissal
//    of these notifications.
// 2. Available Now: Shows currently being watched ("watching").
// 3. Upcoming Episodes: Shows that are fully caught up and waiting for future seasons.

import { useState, useEffect, useCallback, useMemo } from 'react';
import { useAuth } from '../lib/AuthContext';
import { api } from '../lib/api';
import type { ShowStatus } from '../lib/types';
import { CheckCircle2, Calendar, Plus, Archive, Edit3 } from 'lucide-react';
import { motion, AnimatePresence } from 'motion/react';
import { formatDate, getLatestEpisode, hasNewContent, getUnwatchedCount, getNextEpisodeString, hasNewSeasonAnnounced } from '../lib/utils';
import ArchiveModal from './ArchiveModal';
import UpdateProgressModal from './UpdateProgressModal';
import Portal from './Portal';

import ProfileButton from './ProfileButton';
import PageHeader from './PageHeader';

export default function WatchNow({ onAddClick }: { onAddClick: () => void }) {
  const { activeProfile } = useAuth();
  const [shows, setShows] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [showArchiveModal, setShowArchiveModal] = useState<any>(null);
  const [showUpdateModal, setShowUpdateModal] = useState<any>(null);

  const fetchShows = useCallback(async () => {
    if (!activeProfile) return;
    try {
      const [showsData, sourcesData] = await Promise.all([
        api.getShows(),
        api.getSources()
      ]);

      if (Array.isArray(showsData)) {
        const processedShows = showsData.map((s: any) => {
          const source = Array.isArray(sourcesData) 
            ? sourcesData.find(src => src.name.toLowerCase() === (s.service || '').toLowerCase())
            : null;
          
          return {
            ...s,
            isSuspended: source && !source.isActive
          };
        });
        setShows(processedShows);
      } else {
        console.error("Shows API returned non-array data:", showsData);
        setShows([]);
      }
    } catch (error) {
      console.error(error);
      setShows([]);
    } finally {
      setLoading(false);
    }
  }, [activeProfile]);

  useEffect(() => {
    fetchShows();
    
    const handleForceRefresh = () => fetchShows();
    window.addEventListener('mytv-force-refresh-data', handleForceRefresh);
    return () => window.removeEventListener('mytv-force-refresh-data', handleForceRefresh);
  }, [fetchShows]);

  useEffect(() => {
    const checkAutoRefresh = async () => {
      const lastRefresh = localStorage.getItem('last_refresh_date');
      const today = new Date().toISOString().split('T')[0];
      
      if (lastRefresh !== today) {
        // Set immediately to prevent multiple triggers
        localStorage.setItem('last_refresh_date', today);
        setRefreshing(true);
        try {
          await api.refreshShows();
          await fetchShows();
        } catch (e) {
          console.error("Auto-refresh failed", e);
        } finally {
          setRefreshing(false);
        }
      }
    };

    // Delay auto-refresh slightly to prioritize initial content render
    const timeoutId = setTimeout(checkAutoRefresh, 1500);
    return () => clearTimeout(timeoutId);
  }, [fetchShows]);

  const markWatched = async (show: any) => {
    try {
      let nextEpisode = (show.currentEpisode || 0) + 1;
      let nextSeason = show.currentSeason || 1;
      let nextStatus: ShowStatus = 'watching';

      if (show.tmdbData) {
        try {
          const data = typeof show.tmdbData === 'string' ? JSON.parse(show.tmdbData) : show.tmdbData;
          const currentSeasonData = data.seasons?.find((s: any) => s.season_number === nextSeason);
          
          if (currentSeasonData && nextEpisode >= currentSeasonData.episode_count) {
            const nextSeasonData = data.seasons?.find((s: any) => s.season_number === nextSeason + 1);
            if (nextSeasonData && nextSeasonData.episode_count > 0) {
              nextSeason = nextSeason + 1;
              nextEpisode = 0;
            } else {
              nextStatus = 'caught-up';
            }
          }
        } catch (e) {
          console.error("Failed to calculate next episode transition", e);
        }
      }

      await api.updateShow(show.id, {
        currentEpisode: nextEpisode,
        currentSeason: nextSeason,
        status: nextStatus,
        isArchived: 0
      });
      fetchShows();
    } catch (error) {
      console.error(error);
    }
  };

  const startWatchingNewRelease = async (show: any) => {
    try {
      await api.updateShow(show.id, {
        status: 'watching',
        isArchived: 0,
        lastWatchedAt: new Date().toISOString()
      });
      fetchShows();
    } catch (error) {
      console.error(error);
    }
  };

  const dismissNotification = async (show: any, latestS: number, latestE: number) => {
    try {
      await api.updateShow(show.id, {
        lastAcknowledgedEpisode: `S${latestS}E${latestE}`
      });
      fetchShows();
    } catch (error) {
      console.error(error);
    }
  };



  const availableNow = useMemo(() => shows
    .filter(s => {
      if (s.isArchived) return false;
      if (s.isSuspended) return false;
      if (s.status !== 'watching') return false;
      
      const unwatched = getUnwatchedCount(s);
      let airedData = false;
      if (s.tmdbData) {
         try {
            const d = typeof s.tmdbData === 'string' ? JSON.parse(s.tmdbData) : s.tmdbData;
            const seasons = d.seasons || [];
            if (seasons.some((sea: any) => sea.season_number > 0 && (sea.air_date && new Date(sea.air_date) <= new Date()))) {
               airedData = true;
            }
         } catch(e) {}
      } else {
         airedData = true; 
      }
      
      if (unwatched === 0 && airedData) return false;

      return true;
    })
    .sort((a, b) => {
      const timeA = new Date(a.lastWatchedAt || a.createdAt || 0).getTime();
      const timeB = new Date(b.lastWatchedAt || b.createdAt || 0).getTime();
      return timeB - timeA;
    }), [shows]);

  const newReleases = useMemo(() => shows.filter(s => {
    if (!s.isArchived && !s.isSuspended && s.status === 'watching') {
      return false; 
    }
    
    return hasNewContent(s);
  }), [shows]);

  const upcoming = useMemo(() => shows.filter(s => {
    if (s.isArchived || s.isSuspended || hasNewContent(s)) return false;
    if (s.status === 'caught-up') return true;
    if (s.status === 'watching') {
      const unwatched = getUnwatchedCount(s);
      let airedData = false;
      if (s.tmdbData) {
         try {
            const d = typeof s.tmdbData === 'string' ? JSON.parse(s.tmdbData) : s.tmdbData;
            const seasons = d.seasons || [];
            if (seasons.some((sea: any) => sea.season_number > 0 && (sea.air_date && new Date(sea.air_date) <= new Date()))) {
               airedData = true;
            }
         } catch(e) {}
      } else {
         airedData = true;
      }
      if (unwatched === 0 && airedData) return true;
    }
    return false;
  }), [shows]);

  if (loading) return <div className="flex justify-center p-12 text-zinc-400">Loading...</div>;

  return (
    <div className="p-4 pb-24">
      <PageHeader 
        title="Watch Now"
        subtitle="Find something to watch now"
        rightContent={
          <button 
            onClick={onAddClick}
            className="p-1.5 bg-indigo-600 text-white rounded-lg shadow-sm hover:bg-indigo-700 transition-transform active:scale-95 shrink-0"
          >
            <Plus size={20} />
          </button>
        }
      />

      {newReleases.length > 0 && (
        <section className="mb-10">
          <div className="sticky top-0 -mx-4 px-4 py-3 bg-indigo-50/90 dark:bg-indigo-950/90 backdrop-blur-md z-20 mb-4 border-b border-indigo-100/50 dark:border-indigo-900/50 flex items-center justify-between">
            <h2 className="text-xs uppercase tracking-[0.2em] text-indigo-600 dark:text-indigo-400 font-black flex items-center gap-2">
              <span className="w-2 h-2 bg-indigo-600 rounded-full animate-pulse" />
              New Releases
            </h2>
            <span className="text-[10px] bg-indigo-600 text-white px-2 py-0.5 rounded-full font-bold">
              {newReleases.length}
            </span>
          </div>
          <div className="space-y-3 px-1">
            <AnimatePresence mode="popLayout">
              {newReleases.map((show) => {
                const latest = hasNewContent(show);
                if (!latest) return null;
                
                return (
                  <motion.div
                    layout
                    initial={{ opacity: 0, x: -20 }}
                    animate={{ opacity: 1, x: 0 }}
                    exit={{ opacity: 0, scale: 0.95 }}
                    key={`new-${show.id}`}
                    className="bg-indigo-50/30 dark:bg-indigo-900/10 rounded-2xl p-3 border border-indigo-100 dark:border-indigo-900/50 flex gap-4"
                  >
                    <div className="w-12 h-16 bg-indigo-100 dark:bg-indigo-900 rounded-lg overflow-hidden flex-shrink-0 relative">
                      {show.posterUrl && <img src={show.posterUrl} className="w-full h-full object-cover" referrerPolicy="no-referrer" />}
                    </div>
                    <div className="flex-1 min-w-0">
                      <div className="flex justify-between items-start">
                        <div className="min-w-0">
                          <h3 className="font-bold text-zinc-900 dark:text-zinc-100 text-sm truncate">{show.title}</h3>
                          <div className="flex items-center gap-2 mt-0.5">
                            <p className="text-[10px] text-indigo-600 dark:text-indigo-400 font-black uppercase">
                              Season {latest.season} available
                            </p>
                            {show.currentSeason < latest.season && (
                              <span className="text-[8px] bg-red-500 text-white px-1.5 py-0.5 rounded font-black uppercase tracking-wider">New Season</span>
                            )}
                          </div>
                        </div>
                        <button 
                          onClick={() => dismissNotification(show, latest.season, latest.episode)}
                          className="text-[10px] font-black text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 uppercase tracking-tighter"
                        >
                          Dismiss
                        </button>
                      </div>
                      <div className="flex items-center gap-2 mt-2">
                        <button 
                          onClick={() => startWatchingNewRelease(show)}
                          className="text-[10px] font-bold bg-indigo-600 text-white px-3 py-1 rounded-md hover:bg-indigo-700 transition-colors"
                        >
                          Start Watching
                        </button>
                        {!!show.isSuspended && (
                          <span className="text-[8px] font-black text-amber-600 dark:text-amber-500 bg-amber-50 dark:bg-amber-500/10 px-1.5 py-0.5 rounded uppercase border border-amber-100 dark:border-amber-500/20">
                            Source Suspended
                          </span>
                        )}
                        {!!show.isArchived && (
                          <span className="text-[8px] font-black text-zinc-500 bg-zinc-100 dark:bg-zinc-800 px-1.5 py-0.5 rounded uppercase">
                            Archived
                          </span>
                        )}
                      </div>
                    </div>
                  </motion.div>
                );
              })}
            </AnimatePresence>
          </div>
        </section>
      )}

      <section className="mb-10">
        <div className="sticky top-0 -mx-4 px-4 py-3 bg-zinc-50/90 dark:bg-zinc-950/90 backdrop-blur-md z-20 mb-4 border-b border-zinc-100/50 dark:border-zinc-900/50 flex items-center">
          <h2 className="text-xs uppercase tracking-[0.2em] text-zinc-400 font-black">Available Now</h2>
        </div>
        <div className="grid gap-4 px-1">
          <AnimatePresence mode="popLayout">
            {availableNow.length > 0 ? (
              availableNow.map((show) => {
                const isNew = show.lastAiredDate && (new Date().getTime() - new Date(show.lastAiredDate).getTime()) < 7 * 24 * 60 * 60 * 1000;
                const unwatchedCount = getUnwatchedCount(show);

                return (
                  <motion.div
                    layout
                    initial={{ opacity: 0, y: 20 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, scale: 0.95 }}
                    key={show.id}
                    className="bg-white dark:bg-zinc-800 rounded-2xl p-3 shadow-sm border border-zinc-100 dark:border-zinc-700 flex gap-4 overflow-hidden"
                  >
                    <div className="w-16 h-24 bg-zinc-100 dark:bg-zinc-700 rounded-xl overflow-hidden flex-shrink-0 relative shadow-inner">
                      {show.posterUrl ? (
                        <img src={show.posterUrl} alt={show.title} className="w-full h-full object-cover" referrerPolicy="no-referrer" />
                      ) : (
                        <div className="flex items-center justify-center h-full text-zinc-400 font-bold text-[10px] p-2 text-center">
                          {show.title}
                        </div>
                      )}
                      {isNew && (
                        <div className="absolute top-0 left-0 right-0 bg-indigo-600 text-white text-[8px] font-black uppercase py-0.5 text-center tracking-widest shadow-sm z-10">
                          New
                        </div>
                      )}
                    </div>
                    
                    <div className="flex-1 min-w-0 flex flex-col justify-between py-0.5">
                      <div className="relative pr-6">
                        <div className="bg-zinc-100 dark:bg-zinc-900/50 inline-block px-1.5 py-0.5 rounded text-[8px] font-black uppercase text-zinc-500 tracking-wider mb-1">
                          {show.service}
                        </div>
                        <div className="flex items-center gap-2 min-w-0 mb-0.5">
                          <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight truncate text-[15px]">
                            {show.title}
                          </h3>
                          <button 
                            onClick={() => setShowUpdateModal(show)}
                            className="p-1 text-zinc-300 hover:text-indigo-500 transition-colors"
                            title="Edit show details"
                          >
                            <Edit3 size={12} />
                          </button>
                        </div>
                        <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                          <p className="text-xs text-indigo-600 dark:text-indigo-400 font-black">
                            Up Next: {getNextEpisodeString(show)}
                          </p>
                          <div className="flex items-center gap-2 text-[9px] text-zinc-400 font-bold uppercase tracking-tight">
                            {show.totalSeasons && (
                              <span>{show.totalSeasons} {show.totalSeasons === 1 ? 'Season' : 'Seasons'}</span>
                            )}
                            {unwatchedCount !== null && unwatchedCount > 0 && (
                              <span className="text-emerald-600 dark:text-emerald-500">• {unwatchedCount} {unwatchedCount === 1 ? 'episode' : 'episodes'} remaining</span>
                            )}
                          </div>
                        </div>
                      </div>
                      
                      <button
                        onClick={() => markWatched(show)}
                        className="mt-2.5 flex items-center justify-center gap-2 bg-zinc-900 dark:bg-zinc-100 text-white dark:text-zinc-900 py-1.5 rounded-lg text-[11px] font-black shadow-sm transition-all active:scale-95 hover:bg-zinc-800 dark:hover:bg-white"
                      >
                        <CheckCircle2 size={12} />
                        Watched
                      </button>
                    </div>
                  </motion.div>
                );
              } )
            ) : (
              <p className="text-sm text-zinc-400 italic text-center py-8">No shows marked as currently watching.</p>
            )}
          </AnimatePresence>
        </div>
      </section>

      <section>
        <div className="sticky top-0 -mx-4 px-4 py-3 bg-zinc-50/90 dark:bg-zinc-950/90 backdrop-blur-md z-20 mb-4 border-b border-zinc-100/50 dark:border-zinc-900/50 flex items-center">
          <h2 className="text-xs uppercase tracking-[0.2em] text-zinc-400 font-black">Upcoming Episodes</h2>
        </div>
        <div className="grid gap-3 px-1">
          {upcoming.length > 0 ? (
            upcoming.map((show) => {
              const announcedSeason = hasNewSeasonAnnounced(show);
              return (
              <div 
                key={show.id}
                className="group flex items-center gap-4 p-3 bg-zinc-50 dark:bg-zinc-800/50 rounded-xl border border-dashed border-zinc-200 dark:border-zinc-700"
              >
                <div className="w-10 h-14 bg-zinc-200 dark:bg-zinc-700 rounded flex-shrink-0 overflow-hidden">
                  {show.posterUrl && <img src={show.posterUrl} className="w-full h-full object-cover grayscale opacity-50" referrerPolicy="no-referrer" />}
                </div>
                <div className="flex-1 min-w-0">
                  <div className="flex items-center gap-2 min-w-0">
                    <h3 className="font-bold text-zinc-800 dark:text-zinc-200 text-sm truncate">{show.title}</h3>
                    {announcedSeason && (
                      <span className="text-[8px] bg-indigo-100 dark:bg-indigo-900/50 text-indigo-600 dark:text-indigo-400 border border-indigo-200 dark:border-indigo-800 px-1.5 py-0.5 rounded font-black uppercase tracking-wider whitespace-nowrap hidden sm:inline-block">
                        S{announcedSeason} Announced
                      </span>
                    )}
                    <button 
                      onClick={() => setShowUpdateModal(show)}
                      className="p-1 text-zinc-400 hover:text-indigo-500 transition-all ml-auto sm:ml-0"
                      title="Edit show details"
                    >
                      <Edit3 size={12} />
                    </button>
                  </div>
                  <div className="flex items-center gap-1.5 text-xs text-zinc-500 font-medium mt-0.5">
                    <Calendar size={12} />
                    {show.nextEpisodeReleaseDate ? (
                      <span>Next: {formatDate(show.nextEpisodeReleaseDate)}</span>
                    ) : (
                      <span className="italic">Return date unknown</span>
                    )}
                  </div>
                </div>
                <button 
                  onClick={() => setShowArchiveModal(show)}
                  className="p-2 text-zinc-400 hover:text-indigo-500 transition-opacity ml-auto shrink-0"
                  title="Archive completed show"
                >
                  <Archive size={16} />
                </button>
              </div>
            )})
          ) : (
            <p className="text-sm text-zinc-400 italic text-center py-4">No upcoming shows tracked.</p>
          )}
        </div>
      </section>

      <AnimatePresence>
        {showArchiveModal && (
          <Portal>
            <ArchiveModal 
              show={showArchiveModal} 
              onClose={() => setShowArchiveModal(null)} 
              onSuccess={fetchShows}
            />
          </Portal>
        )}
        {showUpdateModal && (
          <Portal>
            <UpdateProgressModal 
              show={showUpdateModal} 
              isOpen={!!showUpdateModal}
              onClose={() => setShowUpdateModal(null)} 
              onSuccess={fetchShows}
            />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}
