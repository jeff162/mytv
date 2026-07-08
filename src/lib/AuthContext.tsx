/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// --- Authentication Coordination Model ---
// Shows are always persisted in the server's SQLite database; this
// context decides whether the deployment requires Firebase Auth on
// top of that.
// - Default deployments run with `AUTHORIZATION_REQUIRED=false` (the
//   server's `/api/config` returns `authorizationRequired: false`).
//   The client uses a synthetic `local` account and lets users pick
//   from SQLite-backed local profiles.
// - When `authorizationRequired` is true, the client wires up
//   Firebase Google Auth and forwards the Firebase uid as the
//   `x-account-id` header on each request.
// - Callers always read `account.uid` and `activeProfile` without
//   caring which path produced them.
//
// All HTTP goes through the shared `api` client (src/lib/api.ts) so
// this context inherits the same offline queueing, cached-fallback
// behavior, and auth-header scheme as everything else in the app.

/// <reference types="vite/client" />
import React, { createContext, useContext, useEffect, useState } from 'react';
import type { User } from 'firebase/auth';
import { firebaseConfig } from './firebaseConfig';
import { api } from './api';
import { useToast } from './ToastContext';
import type { AppConfig, Profile } from './types';

interface AuthContextType {
  account: User | null;
  activeProfile: Profile | null;
  loading: boolean;
  login: () => Promise<void>;
  logout: () => Promise<void>;
  profiles: Profile[];
  serverConfig: AppConfig | null;
  switchProfile: (profile: Profile | null) => void;
  updateProfile: (id: string, updates: { name?: string, avatar?: string, initials?: string }) => Promise<void>;
  createProfile: (name: string, avatar?: string) => Promise<void>;
  deleteProfile: (id: string) => Promise<void>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const toast = useToast();
  const [account, setAccount] = useState<User | null>(null);
  const [activeProfile, setActiveProfile] = useState<Profile | null>(null);
  const [loading, setLoading] = useState(true);
  const [profiles, setProfiles] = useState<Profile[]>([]);
  const [serverConfig, setServerConfig] = useState<AppConfig | null>(null);

  // The api client derives the `x-account-id` header from
  // localStorage.mytv_authorization_required / firebase.auth.currentUser.
  // We make sure both are correctly set before calling api.getProfiles().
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
    const initAuth = async () => {
      try {
        let config: AppConfig = { authorizationRequired: false, hasTmdb: false, serverName: 'MyTV' };
        try {
          config = await api.getConfig();
        } catch (err: any) {
          console.warn("Config fetch failed", err.message);
        }

        setServerConfig(config);
        // Set this *before* any profile fetch so the api client knows
        // which mode we're in when it builds the auth header.
        localStorage.setItem('mytv_authorization_required', config.authorizationRequired ? 'true' : 'false');

        if (!config.authorizationRequired || !firebaseConfig.apiKey) {
          const dummyAccount = { uid: 'local', email: 'local@mytv.app' } as User;
          setAccount(dummyAccount);

          const localProfiles = await fetchProfiles();
          const savedProfileId = localStorage.getItem('mytv_profile_id');
          const profile = localProfiles.find((p) => p.id === savedProfileId);

          setActiveProfile(profile ?? null);
          setLoading(false);
          return;
        }

        const { onAuthStateChanged, auth, signOut, db } = await import('./firebase');
        const { doc, getDoc } = await import('firebase/firestore');

        const unsubscribe = onAuthStateChanged(auth, async (user) => {
          if (user && user.email) {
            const requireAllowlist = import.meta.env.VITE_REQUIRE_ALLOWLIST === 'true';

            if (requireAllowlist) {
              let isAllowed = false;
              const email = user.email.toLowerCase();

              const allowedEmailsStr = import.meta.env.VITE_ALLOWED_EMAILS;
              if (allowedEmailsStr) {
                const allowedEmails = allowedEmailsStr.split(',').map((e: string) => e.trim().toLowerCase());
                if (allowedEmails.includes(email)) {
                  isAllowed = true;
                }
              }

              if (!isAllowed && db) {
                try {
                  const userDoc = await getDoc(doc(db, 'allowed_users', email));
                  if (userDoc.exists()) {
                    isAllowed = true;
                  }
                } catch (e) {
                  console.error("Error checking Firestore allowlist:", e);
                }
              }

              if (!isAllowed) {
                toast.error(`Access Denied: The email ${user.email} is not authorized to use this app. Give this email to the administrator to be invited.`);
                await signOut(auth);
                setAccount(null);
                setActiveProfile(null);
                setLoading(false);
                return;
              }
            }

            setAccount(user);
            const userProfiles = await fetchProfiles();
            const savedProfileId = localStorage.getItem('mytv_profile_id');
            const profile = userProfiles.find((p) => p.id === savedProfileId);
            setActiveProfile(profile ?? null);
          } else {
            setAccount(null);
            setActiveProfile(null);
          }
          setLoading(false);
        });
        return unsubscribe;
      } catch (err) {
        console.error("Auth init failed", err);
        setLoading(false);
      }
    };

    const cleanupPromise = initAuth();
    return () => {
      cleanupPromise.then(unsubscribe => {
        if (typeof unsubscribe === 'function') unsubscribe();
      });
    };
  }, []);

  const login = async () => {
    if (!serverConfig?.authorizationRequired) return;

    if (firebaseConfig.apiKey) {
      try {
        const { auth, googleProvider, signInWithPopup } = await import('./firebase');
        // Force account selection to avoid "silent" failures or cache issues
        googleProvider.setCustomParameters({ prompt: 'select_account' });
        await signInWithPopup(auth, googleProvider);
      } catch (error: any) {
        console.error("Login failed:", error);
        if (error.code === 'auth/popup-blocked') {
          toast.error("The login popup was blocked by your browser. Please allow popups for this site and try again.");
        } else if (error.code === 'auth/popup-closed-by-user') {
          toast.info("The login window was closed before completion.\n\nTip: If you're seeing a blank window, try opening this app in a new tab using the icon in the top-right corner of the preview.");
        } else if (error.code === 'auth/unauthorized-domain') {
          toast.error(`Domain Unauthorized: ${window.location.hostname} is not whitelisted in Firebase Console.\n\nTo fix this:\n1. Go to Firebase Console > Authentication > Settings > Authorized domains\n2. Add: ${window.location.hostname}`);
        } else if (error.code === 'auth/cancelled-popup-request') {
          console.log("Previous login request cancelled.");
        } else {
          toast.error(`Login failed: ${error.message}`);
        }
      }
    }
  };

  const logout = async () => {
    localStorage.removeItem('mytv_profile_id');
    setActiveProfile(null);

    if (firebaseConfig.apiKey && account?.uid !== 'local') {
      try {
        const { auth, signOut } = await import('./firebase');
        await signOut(auth);
      } catch (error) {
        console.error("Logout failed", error);
      }
    }
  };

  const switchProfile = (profile: Profile | null) => {
    if (profile) {
      localStorage.setItem('mytv_profile_id', profile.id);
      setActiveProfile(profile);
    } else {
      localStorage.removeItem('mytv_profile_id');
      setActiveProfile(null);
    }
    // Need to trigger a refresh across the app so API loads user data
    window.dispatchEvent(new CustomEvent('mytv-hard-refresh'));
  };

  const updateProfile = async (id: string, updates: { name?: string, avatar?: string, initials?: string }) => {
    try {
      const updated = await api.updateProfile(id, updates);
      await fetchProfiles();
      if (activeProfile?.id === id) {
        setActiveProfile({
          ...activeProfile,
          name: updated.name ?? activeProfile.name,
          avatar: updated.avatar ?? activeProfile.avatar,
        });
      }
    } catch (e) {
      console.error(e);
    }
  };

  const createProfile = async (name: string, avatar?: string) => {
    try {
      const newProfile = await api.createProfile({ name, avatar });
      await fetchProfiles();
      // If the request was queued offline, fetchWithAuth returns
      // `{ success: true, offline: true, id: 'offline-...' }` rather
      // than a real Profile. Skip the auto-switch in that case so we
      // don't activate a placeholder; the real profile will surface
      // after the queue flushes.
      if (newProfile && 'name' in newProfile && !activeProfile) {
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
    <AuthContext.Provider value={{
      account,
      activeProfile,
      loading,
      login,
      logout,
      profiles,
      serverConfig,
      switchProfile,
      updateProfile,
      createProfile,
      deleteProfile
    }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error('useAuth must be used within an AuthProvider');
  }
  return context;
}
