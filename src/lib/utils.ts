import { clsx, type ClassValue } from 'clsx';
import { twMerge } from 'tailwind-merge';

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}

export function getLatestEpisodeFromData(data: any) {
  if (!data) return null;
  try {
    const tmdbData = typeof data === 'string' ? JSON.parse(data) : data;
    if (!tmdbData.seasons || tmdbData.seasons.length === 0) return null;
    
    // Support both snake_case and camelCase season objects
    const airedSeasons = tmdbData.seasons.filter((s: any) => {
      const seasonNum = s.season_number ?? s.seasonNumber;
      if (seasonNum === 0) return false;
      const airDate = s.air_date ?? s.airDate;
      if (!airDate) return false;
      return new Date(airDate) <= new Date();
    });

    if (airedSeasons.length === 0) return null;
    const latestSeason = airedSeasons[airedSeasons.length - 1];
    
    return {
      season: latestSeason.season_number ?? latestSeason.seasonNumber,
      episode: latestSeason.episode_count ?? latestSeason.episodeCount ?? 0
    };
  } catch (e) {
    return null;
  }
}

export function getLatestEpisode(show: any) {
  if (!show || !show.tmdbData) return null;
  return getLatestEpisodeFromData(show.tmdbData);
}

export function hasNewContent(show: any) {
  const latest = getLatestEpisode(show);
  if (!latest) return false;

  // For something that has been archived early - where the user didn't finish watching
  // - we shouldn't ever tell them that there are new episodes available
  if (show.isArchived && show.status === 'archived') {
    return false;
  }

  const isAhead = latest.season > show.currentSeason || (latest.season === show.currentSeason && latest.episode > show.currentEpisode);
  if (!isAhead) return false;

  if (show.lastAcknowledgedEpisode === `S${latest.season}E${latest.episode}`) return false;

  // Let's say if there is more than 1 unwatched episode, we just update the 'new releases date' quietly
  // (In the UI context, this means we just don't show it as a "New Release" badge/notification)
  let unwatchedCount = 0;
  if (show.tmdbData) {
    try {
      const data = typeof show.tmdbData === 'string' ? JSON.parse(show.tmdbData) : show.tmdbData;
      const seasons = data.seasons || [];
      let totalWatched = 0;
      let totalAired = 0;
      
      seasons.forEach((s: any) => {
        if (s.season_number === 0) return;
        if (!s.air_date || new Date(s.air_date) <= new Date()) {
          totalAired += s.episode_count;
        }
        
        if (s.season_number < show.currentSeason) {
          totalWatched += s.episode_count;
        } else if (s.season_number === show.currentSeason) {
          totalWatched += Math.min(show.currentEpisode, s.episode_count);
        }
      });
      unwatchedCount = Math.max(0, totalAired - totalWatched);
    } catch (e) {
      unwatchedCount = 0;
    }
  }

  if (unwatchedCount > 1) {
    return false;
  }

  return latest;
}
export function hasUnacknowledgedContent(show: any) {
  // We use the same shared helper logic (hasNewContent) across all library tabs 
  // (Active, Suspended, Archived) to determine if a notification badge should be shown.
  // This consistently applies the "Early Archive/Suspend New Episode Notification Rule"
  // (documented in AGENTS.md and docs/architecture.md).
  return !!hasNewContent(show);
}

export function hasNewSeasonAnnounced(show: any) {
  if (!show || !show.tmdbData) return false;
  try {
    const data = typeof show.tmdbData === 'string' ? JSON.parse(show.tmdbData) : show.tmdbData;
    const seasons = data.seasons || [];
    // Find the highest season that has 0 episodes and is greater than or equal to current season
    const announcedSeason = seasons.find((s: any) => s.season_number > 0 && s.episode_count === 0 && s.season_number >= show.currentSeason);
    
    if (announcedSeason) {
      // Don't show "announced" if the show is ended or canceled
      if (data.status === 'Ended' || data.status === 'Canceled') return false;
      return announcedSeason.season_number;
    }
  } catch (e) {
  }
  return false;
}

export function formatDate(dateStr?: string) {
  if (!dateStr) return null;
  try {
    const date = new Date(dateStr);
    return new Intl.DateTimeFormat('en-US', {
      month: 'short',
      day: 'numeric',
      year: 'numeric'
    }).format(date);
  } catch (e) {
    return dateStr;
  }
}

export function getNextEpisodeString(show: any) {
  let nextEp = (show.currentEpisode || 0) + 1;
  let nextSeason = show.currentSeason || 1;
  
  if (show.tmdbData) {
    try {
      const data = typeof show.tmdbData === 'string' ? JSON.parse(show.tmdbData) : show.tmdbData;
      const currentSeasonData = data.seasons?.find((s: any) => s.season_number === nextSeason);
      if (currentSeasonData && currentSeasonData.episode_count > 0 && nextEp > currentSeasonData.episode_count) {
        const nextSeasonData = data.seasons?.find((s: any) => s.season_number === nextSeason + 1);
        if (nextSeasonData && nextSeasonData.episode_count > 0) {
           nextSeason += 1;
           nextEp = 1;
        } else {
           nextEp = currentSeasonData.episode_count;
        }
      } else if (currentSeasonData && currentSeasonData.episode_count === 0) {
           nextEp = 1;
      }
    } catch(e) {}
  }
  
  return `S${nextSeason} E${nextEp}`;
}

export function isFullyWatched(show: any) {
  if (show.tmdbData) {
    try {
      const data = typeof show.tmdbData === 'string' ? JSON.parse(show.tmdbData) : show.tmdbData;
      if (data.status === 'Returning Series' || data.status === 'In Production') {
        return false;
      }
      const seasons = data.seasons || [];
      if (seasons.length > 0) {
        const maxSeason = Math.max(...seasons.filter((s:any)=>s.season_number > 0).map((s:any)=>s.season_number));
        if (show.currentSeason < maxSeason) return false;
        
        const lastSeason = seasons.find((s:any)=>s.season_number === maxSeason);
        if (lastSeason && lastSeason.episode_count === 0) return false;
        
        if (lastSeason && show.currentEpisode < lastSeason.episode_count) return false;
        
        return true;
      }
    } catch(e) {}
  }
  
  if (!show.totalSeasons) return false;
  if (show.currentSeason < show.totalSeasons) return false;
  return true;
}

export function getUnwatchedCount(show: any) {
  let unwatchedCount = 0;
  if (show.tmdbData) {
    try {
      const data = typeof show.tmdbData === 'string' ? JSON.parse(show.tmdbData) : show.tmdbData;
      const seasons = data.seasons || [];
      let totalWatched = 0;
      let totalAired = 0;
      
      seasons.forEach((s: any) => {
        if (s.season_number === 0) return;
        if (s.air_date && new Date(s.air_date) <= new Date()) {
          totalAired += s.episode_count || 0;
        }
        
        if (s.season_number < show.currentSeason) {
          totalWatched += s.episode_count || 0;
        } else if (s.season_number === show.currentSeason) {
          totalWatched += Math.min(show.currentEpisode || 0, s.episode_count || 0);
        }
      });
      unwatchedCount = Math.max(0, totalAired - totalWatched);
    } catch (e) {
      unwatchedCount = 0;
    }
  }
  return unwatchedCount;
}
