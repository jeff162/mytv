/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Profile Session Model ---
// There is no login: this context tracks which SQLite-backed
// profile the user has picked (persisted as `mytv_profile_id`) plus
// the server's `/api/config`.
//
// All HTTP goes through the shared `api` client (src/lib/api.ts) so
// this context inherits the same offline queueing, cached-fallback
// behavior, and profile-header scheme as everything else in the app.
//
// When the server answers that it no longer has the active profile
// (PROFILE_GONE_EVENT from api.ts), the page leaves it for the profile list
// and says why there, since staying would only fail each request, and a
// change made to it could not be saved anywhere. The note is kept in
// sessionStorage because leaving a profile remounts the whole app.

/// <reference types="vite/client" />
import React, { createContext, useContext, useEffect, useState } from "react";
import { api, PROFILE_GONE_EVENT, type ProfileGone } from "./api";
import type { AppConfig, HouseholdLeave, Profile, ProfileInput, ProfileUpdate } from "./types";

const PROFILE_GONE_NOTICE_KEY = "mytv_profile_gone";

/** Why the page left a profile for the profile list. */
export interface ProfileGoneNotice {
  name: string;
  takenLocal: boolean;
}

function readProfileGoneNotice(): ProfileGoneNotice | null {
  try {
    const notice = JSON.parse(sessionStorage.getItem(PROFILE_GONE_NOTICE_KEY) ?? "null");
    return typeof notice?.name === "string"
      ? { name: notice.name, takenLocal: notice.takenLocal === true }
      : null;
  } catch {
    return null;
  }
}

interface AuthContextType {
  activeProfile: Profile | null;
  profileGoneNotice: ProfileGoneNotice | null;
  dismissProfileGoneNotice: () => void;
  loading: boolean;
  profiles: Profile[];
  serverConfig: AppConfig | null;
  switchProfile: (profile: Profile | null) => void;
  updateProfile: (id: string, updates: ProfileUpdate) => Promise<void>;
  setHouseholdSources: (
    id: string,
    useHouseholdSources: boolean,
    householdLeave?: HouseholdLeave,
  ) => Promise<void>;
  setProfileOwner: (id: string, deviceId: string | null) => Promise<void>;
  createProfile: (input: ProfileInput) => Promise<void>;
  deleteProfile: (id: string) => Promise<void>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [activeProfile, setActiveProfile] = useState<Profile | null>(null);
  const [loading, setLoading] = useState(true);
  const [profiles, setProfiles] = useState<Profile[]>([]);
  const [serverConfig, setServerConfig] = useState<AppConfig | null>(null);
  const [profileGoneNotice, setProfileGoneNotice] = useState(readProfileGoneNotice);

  const fetchProfiles = async (): Promise<Profile[]> => {
    try {
      const data = await api.getProfiles();
      const arr = Array.isArray(data) ? data : [];
      setProfiles(arr);
      return arr;
    } catch (e) {
      console.warn("Profiles fetch failed", e);
      setProfiles([]);
      return [];
    }
  };

  useEffect(() => {
    const init = async () => {
      try {
        let config: AppConfig = { hasTmdb: false, serverName: "MyTV" };
        try {
          config = await api.getConfig();
        } catch (err: any) {
          console.warn("Config fetch failed", err.message);
        }
        setServerConfig(config);

        const localProfiles = await fetchProfiles();
        const savedProfileId = localStorage.getItem("mytv_profile_id");
        const profile = localProfiles.find((p) => p.id === savedProfileId);
        setActiveProfile(profile ?? null);
      } catch (err) {
        console.error("Profile session init failed", err);
      } finally {
        setLoading(false);
      }
    };

    init();
  }, []);

  const dismissProfileGoneNotice = () => {
    sessionStorage.removeItem(PROFILE_GONE_NOTICE_KEY);
    setProfileGoneNotice(null);
  };

  const switchProfile = (profile: Profile | null) => {
    if (profile) {
      dismissProfileGoneNotice();
      localStorage.setItem("mytv_profile_id", profile.id);
      setActiveProfile(profile);
    } else {
      localStorage.removeItem("mytv_profile_id");
      setActiveProfile(null);
    }
    // Need to trigger a refresh across the app so API loads user data
    window.dispatchEvent(new CustomEvent("mytv-hard-refresh"));
  };

  useEffect(() => {
    const handleProfileGone = (event: Event) => {
      const gone = (event as CustomEvent<ProfileGone>).detail;
      if (!activeProfile || gone.profileId !== activeProfile.id) return;
      const notice = { name: activeProfile.name, takenLocal: gone.takenLocal };
      sessionStorage.setItem(PROFILE_GONE_NOTICE_KEY, JSON.stringify(notice));
      setProfileGoneNotice(notice);
      switchProfile(null);
    };
    window.addEventListener(PROFILE_GONE_EVENT, handleProfileGone);
    return () => window.removeEventListener(PROFILE_GONE_EVENT, handleProfileGone);
  }, [activeProfile]);

  const updateProfile = async (id: string, updates: ProfileUpdate) => {
    try {
      const updated = await api.updateProfile(id, updates);
      await fetchProfiles();
      if (activeProfile?.id === id) {
        setActiveProfile({
          ...activeProfile,
          name: updated.name ?? activeProfile.name,
          // A queued offline save returns no profile, so keep what is shown.
          initials: "initials" in updated ? updated.initials : activeProfile.initials,
          color: updated.color ?? activeProfile.color,
          searchForMatches:
            updated.searchForMatches ??
            (updates.searchForMatches === undefined
              ? activeProfile.searchForMatches
              : updates.searchForMatches
                ? 1
                : 0),
        });
      }
    } catch (e) {
      console.error(e);
    }
  };

  // Joins or leaves the household source list. Throws when the server
  // refuses or can't be reached, for the confirmation to say so.
  const setHouseholdSources = async (
    id: string,
    useHouseholdSources: boolean,
    householdLeave?: HouseholdLeave,
  ) => {
    const updated = await api.setHouseholdSources(id, useHouseholdSources, householdLeave);
    await fetchProfiles();
    if (activeProfile?.id === id) setActiveProfile({ ...activeProfile, ...updated });
    // The profile's source list is another one now. LibraryContext owns
    // this event's listener.
    window.dispatchEvent(new CustomEvent("mytv-force-refresh-data"));
  };

  // Gives the profile to a device, or leaves it unowned with null. Throws
  // when the server refuses or can't be reached, for the editor to say so.
  const setProfileOwner = async (id: string, deviceId: string | null) => {
    const updated = await api.setProfileOwner(id, deviceId);
    await fetchProfiles();
    if (activeProfile?.id === id) setActiveProfile({ ...activeProfile, ...updated });
  };

  const createProfile = async (input: ProfileInput) => {
    try {
      const newProfile = await api.createProfile(input);
      await fetchProfiles();
      // If the request was queued offline, fetchWithAuth returns
      // `{ success: true, offline: true, id: 'offline-...' }` rather
      // than a real Profile. Skip the auto-switch in that case so we
      // don't activate a placeholder; the real profile will surface
      // after the queue flushes.
      if (newProfile && "name" in newProfile && !activeProfile) {
        switchProfile(newProfile);
      }
    } catch (e) {
      console.error(e);
    }
  };

  const deleteProfile = async (id: string) => {
    try {
      await api.deleteProfile(id);
      await fetchProfiles();
      if (activeProfile?.id === id) {
        switchProfile(null);
      }
    } catch (e) {
      console.error(e);
    }
  };

  return (
    <AuthContext.Provider
      value={{
        activeProfile,
        profileGoneNotice,
        dismissProfileGoneNotice,
        loading,
        profiles,
        serverConfig,
        switchProfile,
        updateProfile,
        setHouseholdSources,
        setProfileOwner,
        createProfile,
        deleteProfile,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error("useAuth must be used within an AuthProvider");
  }
  return context;
}
