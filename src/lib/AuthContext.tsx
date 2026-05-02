// --- Authentication Coordination Model ---
// This context bridges the gap between Firebase Auth and the Local SQLite system.
// - Callers simply use `user.uid` to identify the current session, ignoring whether
//   it came from Firebase or local storage.
// - If Firebase is missing (determined gracefully) or the server declares `localDbMode`,
//   it falls back to loading SQLite profiles via REST and tracking the active one in `localStorage`.
// - It handles the popup flow to ensure reliable login tracking across preview domains.

/// <reference types="vite/client" />
import React, { createContext, useContext, useEffect, useState } from 'react';
import type { User } from 'firebase/auth';
import _firebaseConfig from '../../firebase-applet-config.json';

const firebaseConfig = _firebaseConfig as any;

interface AuthContextType {
  account: User | null;
  activeProfile: any | null;
  loading: boolean;
  login: () => Promise<void>;
  logout: () => Promise<void>;
  profiles: any[];
  serverConfig: any;
  switchProfile: (profile: any) => void;
  updateProfile: (id: string, updates: { name?: string, avatar?: string, initials?: string }) => Promise<void>;
  createProfile: (name: string, avatar?: string) => Promise<void>;
  deleteProfile: (id: string) => Promise<void>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [account, setAccount] = useState<User | null>(null);
  const [activeProfile, setActiveProfile] = useState<any | null>(null);
  const [loading, setLoading] = useState(true);
  const [profiles, setProfiles] = useState<any[]>([]);
  const [serverConfig, setServerConfig] = useState<any>(null);

  const fetchProfiles = async (currentAccountId?: string) => {
    try {
      const headers: any = {};
      // If we have an override account ID, use it, else try to use state if present (which it might not be during init)
      if (currentAccountId) headers['x-account-id'] = currentAccountId;
      
      const controller = new AbortController();
      const timeoutId = setTimeout(() => controller.abort(), 4000);
      const response = await fetch('/api/profiles', { headers, signal: controller.signal });
      clearTimeout(timeoutId);
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const data = await response.json();
      localStorage.setItem('mytv_profiles_cache', JSON.stringify(data));
      setProfiles(data || []);
      return data || [];
    } catch (e) {
      console.warn("Profiles fetch failed, using cache", e);
      const cached = localStorage.getItem('mytv_profiles_cache');
      const data = cached ? JSON.parse(cached) : [];
      setProfiles(data);
      return data;
    }
  };

  useEffect(() => {
    const initAuth = async () => {
      try {
        let config: any = { localDbMode: false };
        try {
          const controller = new AbortController();
          const timeoutId = setTimeout(() => controller.abort(), 3000);
          const configRes = await fetch('/api/config', { signal: controller.signal });
          clearTimeout(timeoutId);
          if (!configRes.ok) throw new Error("Config fetch failed");
          config = await configRes.json();
          localStorage.setItem('mytv_config_cache', JSON.stringify(config));
        } catch (err: any) {
          console.warn("Config fetch failed, using cache", err.message);
          const cached = localStorage.getItem('mytv_config_cache');
          if (cached) config = JSON.parse(cached);
        }
        
        setServerConfig(config);
        localStorage.setItem('mytv_local_db', config.localDbMode ? 'true' : 'false');

        if (config.localDbMode || !firebaseConfig.apiKey) {
          const dummyAccount = { uid: 'local', email: 'local@mytv.app' } as User;
          setAccount(dummyAccount);
          
          const localProfiles = await fetchProfiles('local');
          const savedProfileId = localStorage.getItem('mytv_profile_id');
          const profile = localProfiles.find((p: any) => p.id === savedProfileId);
          
          setActiveProfile(profile || null);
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
                alert(`Access Denied: The email ${user.email} is not authorized to use this app. Give this email to the administrator to be invited.`);
                await signOut(auth);
                setAccount(null);
                setActiveProfile(null);
                setLoading(false);
                return;
              }
            }
            
            setAccount(user);
            const userProfiles = await fetchProfiles(user.uid);
            const savedProfileId = localStorage.getItem('mytv_profile_id');
            const profile = userProfiles.find((p: any) => p.id === savedProfileId);
            setActiveProfile(profile || null);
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
    if (serverConfig?.localDbMode) return;
    
    if (firebaseConfig.apiKey) {
      try {
        const { auth, googleProvider, signInWithPopup } = await import('./firebase');
        // Force account selection to avoid "silent" failures or cache issues
        googleProvider.setCustomParameters({ prompt: 'select_account' });
        await signInWithPopup(auth, googleProvider);
      } catch (error: any) {
        console.error("Login failed:", error);
        if (error.code === 'auth/popup-blocked') {
          alert("The login popup was blocked by your browser. Please allow popups for this site and try again.");
        } else if (error.code === 'auth/popup-closed-by-user') {
          alert("The login window was closed before completion. \n\nTip: If you're seeing a blank window, try opening this app in a new tab using the icon in the top-right corner of the preview.");
        } else if (error.code === 'auth/unauthorized-domain') {
          alert(`Domain Unauthorized: ${window.location.hostname} is not whitelisted in Firebase Console.\n\nTo fix this:\n1. Go to Firebase Console > Authentication > Settings > Authorized domains\n2. Add: ${window.location.hostname}`);
        } else if (error.code === 'auth/cancelled-popup-request') {
          console.log("Previous login request cancelled.");
        } else {
          alert(`Login failed: ${error.message}`);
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

  const switchProfile = (profile: any) => {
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
      const response = await fetch(`/api/profiles/${id}`, {
        method: 'PATCH',
        headers: { 
          'Content-Type': 'application/json',
          'x-account-id': account?.uid || 'local'
        },
        body: JSON.stringify(updates)
      });
      const updated = await response.json();
      await fetchProfiles(account?.uid);
      if (activeProfile?.id === id) {
        setActiveProfile({
          ...activeProfile,
          name: updated.name || activeProfile.name,
          avatar: updated.avatar || activeProfile.avatar
        });
      }
    } catch (e) {
      console.error(e);
    }
  };

  const createProfile = async (name: string, avatar?: string) => {
    try {
      const response = await fetch('/api/profiles', {
        method: 'POST',
        headers: { 
          'Content-Type': 'application/json',
          'x-account-id': account?.uid || 'local'
        },
        body: JSON.stringify({ name, avatar })
      });
      const newProfile = await response.json();
      await fetchProfiles(account?.uid);
      if (!activeProfile) {
        switchProfile(newProfile);
      }
    } catch (e) {
      console.error(e);
    }
  };

  const deleteProfile = async (id: string) => {
    try {
      await fetch(`/api/profiles/${id}`, {
        method: 'DELETE',
        headers: { 'x-account-id': account?.uid || 'local' }
      });
      await fetchProfiles(account?.uid);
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
