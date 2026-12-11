/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect, useRef, useMemo, useCallback } from "react";
import { AuthProvider, useAuth } from "./lib/AuthContext";
import { LibraryProvider, useLibrary } from "./lib/LibraryContext";
import { RecsProvider, useRecs } from "./lib/RecsContext";
import { ToastProvider, useToast } from "./lib/ToastContext";
import Navigation from "./components/Navigation";
import WatchNow from "./components/WatchNow";
import ShowList from "./components/ShowList";
import RecList from "./components/RecList";
import AddShowModal from "./components/AddShowModal";
import LocalProfileManager from "./components/LocalProfileManager";
import PullToRefresh from "./components/PullToRefresh";
import Portal from "./components/Portal";
import ProfileButton from "./components/ProfileButton";
import PageHeader from "./components/PageHeader";
import NeedsServer from "./components/NeedsServer";
import SourceManager from "./components/SourceManager";
import DataManager from "./components/DataManager";
import CertificatePanel from "./components/CertificatePanel";
import CertificateChangedNotice from "./components/CertificateChangedNotice";
import DeviceSetupPanel from "./components/DeviceSetupPanel";
import { api, type ReplayRefusal, type ReplayRefusals } from "./lib/api";
import { useAccountSettings } from "./lib/useAccountSettings";
import { SHARED_MESSAGES } from "./lib/sharedMessages";
import type { AccountSettings, HttpsInfo, ServerCertificate } from "./lib/types";
import {
  Tv,
  Settings as SettingsIcon,
  Sparkles,
  RefreshCw,
  Loader2,
  User as UserIcon,
  Camera,
  Trash2,
  Check,
  X,
  Radio,
  ChevronRight,
  Database,
  WifiOff,
  Info,
  ExternalLink,
  Home,
  ShieldCheck,
  QrCode,
} from "lucide-react";
import { motion, AnimatePresence } from "motion/react";

const subscribeToOnline = (callback: () => void) => {
  const enhancedCallback = () => {
    callback();
    if (navigator.onLine) {
      api.processSyncQueue();
    }
  };
  window.addEventListener("online", enhancedCallback);
  window.addEventListener("offline", enhancedCallback);
  window.addEventListener("server-reachable-status", callback);
  window.addEventListener("protocol-refusal", callback);
  return () => {
    window.removeEventListener("online", enhancedCallback);
    window.removeEventListener("offline", enhancedCallback);
    window.removeEventListener("server-reachable-status", callback);
    window.removeEventListener("protocol-refusal", callback);
  };
};

// What the user is told about queued changes the server refused on replay.
function refusedChangesMessage(reason: ReplayRefusal, count: number): string {
  const one = count === 1;
  const subject = one
    ? "A change made offline wasn't saved"
    : `${count} changes made offline weren't saved`;
  switch (reason) {
    case "stale":
      return `${subject}, because ${one ? "the title was" : "those titles were"} changed on another device first.`;
    case "staleSource":
      return one
        ? "A change has been dropped due to a conflict with an earlier change."
        : `${count} changes have been dropped due to conflicts with earlier changes.`;
    case "restored":
      return `${subject}, because the data ${one ? "it" : "they"} changed was restored or cleared on the server.`;
    case "outdated":
      return `${subject}, because MyTV was updated since.`;
    case "refused":
      return `${subject}, because the server refused ${one ? "it" : "them"}.`;
  }
}

function OfflineIndicator() {
  const toast = useToast();
  useEffect(() => {
    if (navigator.onLine) api.processSyncQueue();
  }, []);

  const isOnline = React.useSyncExternalStore(
    subscribeToOnline,
    () => navigator.onLine && api.isServerReachable(),
    () => true, // fallback for server
  );
  const isOffline = !isOnline;
  // The server speaks another protocol (src/lib/protocol.ts). This page is
  // older when the server was updated, and a reload brings the server's build.
  const protocolRefusal = React.useSyncExternalStore(
    subscribeToOnline,
    () => api.protocolRefusal(),
    () => null,
  );

  const [showToast, setShowToast] = useState(false);
  const [showSyncToast, setShowSyncToast] = useState(false);
  const [checking, setChecking] = useState(false);
  const [stillOffline, setStillOffline] = useState(false);

  // A tap checks the server now, for when the connection is fixed (a VPN
  // started, say) without the browser noticing.
  const retry = async () => {
    if (checking) return;
    setChecking(true);
    const reachable = await api.recheckServer();
    setChecking(false);
    setStillOffline(!reachable);
  };

  useEffect(() => {
    if (!isOffline) setStillOffline(false);
  }, [isOffline]);

  useEffect(() => {
    const handleQueued = () => {
      setShowToast(true);
      setTimeout(() => setShowToast(false), 3000);
    };

    const handleSyncComplete = (event: Event) => {
      window.dispatchEvent(new CustomEvent("mytv-force-refresh-data"));
      const refused: ReplayRefusals = (event as CustomEvent).detail?.refused ?? {};
      const reasons = Object.entries(refused) as Array<[ReplayRefusal, number]>;
      if (reasons.length > 0) {
        for (const [reason, count] of reasons) toast.error(refusedChangesMessage(reason, count));
        return;
      }
      setShowSyncToast(true);
      setTimeout(() => {
        setShowSyncToast(false);
      }, 3000);
    };

    window.addEventListener("offline-action-queued", handleQueued as EventListener);
    window.addEventListener("offline-sync-complete", handleSyncComplete);

    return () => {
      window.removeEventListener("offline-action-queued", handleQueued as EventListener);
      window.removeEventListener("offline-sync-complete", handleSyncComplete);
    };
  }, [toast]);

  return (
    <>
      <AnimatePresence>
        {isOffline && (
          <motion.button
            type="button"
            onClick={protocolRefusal === "client" ? () => window.location.reload() : retry}
            disabled={checking}
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: "auto", opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            className="w-full bg-zinc-800 text-white text-[10px] font-bold uppercase tracking-widest flex items-center justify-center gap-2 py-1.5 z-50 shrink-0 hover:bg-zinc-700 disabled:cursor-wait"
          >
            {checking ? <Loader2 size={12} className="animate-spin" /> : <WifiOff size={12} />}
            {checking
              ? "Checking…"
              : protocolRefusal === "client"
                ? "MyTV was updated · Tap to reload"
                : protocolRefusal === "server"
                  ? "The server needs updating · Tap to retry"
                  : stillOffline
                    ? "Still offline · Tap to retry"
                    : "Offline Mode · Tap to retry"}
          </motion.button>
        )}
      </AnimatePresence>
      <AnimatePresence>
        {showToast && (
          <Portal>
            <motion.div
              initial={{ y: -50, opacity: 0 }}
              animate={{ y: 16, opacity: 1 }}
              exit={{ y: -50, opacity: 0 }}
              className="fixed top-0 left-1/2 -translate-x-1/2 z-[100] bg-indigo-600 text-white px-4 py-3 rounded-2xl shadow-xl flex items-center gap-3 w-[90%] max-w-sm"
            >
              <div className="bg-white/20 p-2 rounded-full">
                <Database size={16} className="text-white" />
              </div>
              <div>
                <div className="text-sm font-bold">Action saved to device</div>
                <div className="text-[10px] opacity-80">It will sync when you are back online.</div>
              </div>
            </motion.div>
          </Portal>
        )}
      </AnimatePresence>
      <AnimatePresence>
        {showSyncToast && (
          <Portal>
            <motion.div
              initial={{ y: -50, opacity: 0 }}
              animate={{ y: 16, opacity: 1 }}
              exit={{ y: -50, opacity: 0 }}
              className="fixed top-0 left-1/2 -translate-x-1/2 z-[100] bg-green-600 text-white px-4 py-3 rounded-2xl shadow-xl flex items-center gap-3 w-[90%] max-w-sm"
            >
              <div className="bg-white/20 p-2 rounded-full">
                <Database size={16} className="text-white" />
              </div>
              <div>
                <div className="text-sm font-bold">Changes synced!</div>
                <div className="text-[10px] opacity-80">Updating interface...</div>
              </div>
            </motion.div>
          </Portal>
        )}
      </AnimatePresence>
    </>
  );
}

// In Local Mode, it uses custom UI to switch/edit SQLite profiles.
function Settings({
  settings,
  updateSettings,
}: {
  settings: AccountSettings;
  updateSettings: (updates: Partial<AccountSettings>) => Promise<void>;
}) {
  const { activeProfile, serverConfig } = useAuth();
  const { refresh } = useLibrary();
  const toast = useToast();
  const [refreshing, setRefreshing] = useState(false);
  const [isSourceManagerOpen, setIsSourceManagerOpen] = useState(false);
  const [isDataManagerOpen, setIsDataManagerOpen] = useState(false);
  const [isAboutOpen, setIsAboutOpen] = useState(false);
  const [isCertificateOpen, setIsCertificateOpen] = useState(false);
  const [isDeviceSetupOpen, setIsDeviceSetupOpen] = useState(false);
  // The certificate of the server's Caddy; null hides Server Certificate (no Caddy authority, or
  // the server could not be reached when Settings opened).
  const [certificate, setCertificate] = useState<ServerCertificate | null>(null);
  // The Flutter build's HTTPS address; null hides Set Up Another Device, for the same reasons.
  const [deviceSetupAddress, setDeviceSetupAddress] = useState<string | null>(null);
  const [serverBuild, setServerBuild] = useState<string | null>(null);
  const [householdConfirm, setHouseholdConfirm] = useState<null | "enable" | "disable">(null);
  const [householdSaving, setHouseholdSaving] = useState(false);

  const showHttps = useCallback((info: HttpsInfo | null) => {
    setCertificate(info?.certificate ?? null);
    setDeviceSetupAddress(info?.flutterWebAddress ?? null);
    setServerBuild(info?.serverBuild ?? null);
  }, []);
  const loadHttps = useCallback(
    async (isCurrent: () => boolean = () => true) => {
      const info = await api.getHttps().catch(() => null);
      if (isCurrent()) showHttps(info);
    },
    [showHttps],
  );

  useEffect(() => {
    let current = true;
    void loadHttps(() => current);
    return () => {
      current = false;
    };
  }, [loadHttps]);

  const handleManualRefresh = async () => {
    if (!navigator.onLine) {
      toast.info("You are currently offline. Cannot refresh.");
      return;
    }
    setRefreshing(true);
    try {
      await refresh();
      toast.success("Watchlist updated with latest air dates!");
    } catch (e) {
      console.error(e);
      toast.error("Refresh failed. Check your internet connection.");
    } finally {
      setRefreshing(false);
    }
  };

  const toggleAI = async () => {
    try {
      await updateSettings({ enableAI: !settings.enableAI });
    } catch {
      toast.error("Failed to update setting. Try again.");
    }
  };

  const requestHouseholdToggle = () => {
    setHouseholdConfirm(settings.householdSources ? "disable" : "enable");
  };

  const confirmHouseholdToggle = async () => {
    setHouseholdSaving(true);
    try {
      await updateSettings({ householdSources: !settings.householdSources });
      setHouseholdConfirm(null);
    } catch {
      toast.error("Failed to update household sources. Try again.");
    } finally {
      setHouseholdSaving(false);
    }
  };

  return (
    <div className="p-4 pb-24">
      <PageHeader
        title="Settings"
        subtitle={activeProfile?.name || "User"}
        rightContent={
          <button
            onClick={handleManualRefresh}
            disabled={refreshing}
            className="p-1.5 text-zinc-400 hover:text-indigo-600 transition-colors bg-white dark:bg-zinc-800 border border-zinc-100 dark:border-zinc-700 rounded-lg shadow-sm shrink-0"
            title="Refresh Watchlist data"
          >
            {refreshing ? <Loader2 className="animate-spin" size={14} /> : <RefreshCw size={14} />}
          </button>
        }
      />

      {certificate?.changed && (
        <CertificateChangedNotice
          certificate={certificate}
          onSetUpDevice={deviceSetupAddress ? () => setIsDeviceSetupOpen(true) : null}
          onAnswer={(info) => (info ? showHttps(info) : void loadHttps())}
        />
      )}

      <div className="mb-8">
        <h2 className="text-xs font-bold text-zinc-400 uppercase tracking-widest mb-4 px-1">
          App Settings
        </h2>
        <div className="bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 rounded-2xl overflow-hidden divide-y divide-zinc-100 dark:divide-zinc-800">
          <div className="flex items-center justify-between p-4">
            <div className="flex items-center gap-3">
              <div className="p-2 bg-indigo-50 dark:bg-indigo-950 text-indigo-600 rounded-lg">
                <Sparkles size={18} />
              </div>
              <span className="font-semibold text-zinc-700 dark:text-zinc-200">
                Search for Matches When Adding Shows
              </span>
            </div>
            <button
              onClick={toggleAI}
              className={`w-12 h-6 rounded-full transition-colors relative ${settings.enableAI ? "bg-indigo-600" : "bg-zinc-200 dark:bg-zinc-700"}`}
            >
              <div
                className={`absolute top-1 w-4 h-4 bg-white rounded-full transition-transform ${settings.enableAI ? "left-7" : "left-1"}`}
              />
            </button>
          </div>
          <div className="flex items-center justify-between p-4">
            <div className="flex items-center gap-3">
              <div className="p-2 bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 rounded-lg">
                <Home size={18} />
              </div>
              <span className="font-semibold text-zinc-700 dark:text-zinc-200">
                Household Sources
              </span>
            </div>
            <button
              onClick={requestHouseholdToggle}
              className={`w-12 h-6 rounded-full transition-colors relative ${settings.householdSources ? "bg-indigo-600" : "bg-zinc-200 dark:bg-zinc-700"}`}
            >
              <div
                className={`absolute top-1 w-4 h-4 bg-white rounded-full transition-transform ${settings.householdSources ? "left-7" : "left-1"}`}
              />
            </button>
          </div>
        </div>
        <p className="text-[10px] text-zinc-400 mt-3 px-1 leading-relaxed">
          Disabling show search will use manual entry by default. Household Sources shares one
          source list across every profile in this account; each profile's own list is preserved
          while household mode is on and reappears when it's turned off.
        </p>
      </div>

      <div className="mb-8 space-y-3">
        <h2 className="text-xs font-bold text-zinc-400 uppercase tracking-widest mb-4 px-1">
          Utilities
        </h2>

        <button
          onClick={() => setIsSourceManagerOpen(true)}
          className="w-full flex items-center justify-center gap-3 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
        >
          <Radio size={20} />
          Manage Sources
        </button>

        <button
          onClick={() => setIsDataManagerOpen(true)}
          className="w-full flex items-center justify-center gap-3 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
        >
          <Database size={20} />
          Manage Data
        </button>

        {certificate && (
          <button
            onClick={() => setIsCertificateOpen(true)}
            className="w-full flex items-center justify-center gap-3 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
          >
            <ShieldCheck size={20} />
            Server Certificate
          </button>
        )}

        {deviceSetupAddress && (
          <button
            onClick={() => setIsDeviceSetupOpen(true)}
            className="w-full flex items-center justify-center gap-3 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors"
          >
            <QrCode size={20} />
            {SHARED_MESSAGES.deviceSetupTitle}
          </button>
        )}
      </div>

      <div className="mt-12 flex justify-center">
        <button
          onClick={() => setIsAboutOpen(true)}
          className="inline-flex items-center gap-2 px-4 py-1.5 rounded-full bg-zinc-100 dark:bg-zinc-800 text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors text-xs font-bold"
        >
          <Info size={12} />
          About
        </button>
      </div>
      <AnimatePresence>
        {householdConfirm && (
          <Portal>
            <motion.div
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => !householdSaving && setHouseholdConfirm(null)}
              className="fixed inset-0 z-[95] bg-black/50 backdrop-blur-sm flex items-center justify-center p-4"
            >
              <motion.div
                initial={{ y: 20, opacity: 0 }}
                animate={{ y: 0, opacity: 1 }}
                exit={{ y: 20, opacity: 0 }}
                onClick={(e) => e.stopPropagation()}
                className="w-full max-w-sm rounded-3xl bg-white dark:bg-zinc-950 border border-zinc-200 dark:border-zinc-800 shadow-2xl p-6"
              >
                <div className="w-12 h-12 mx-auto mb-4 bg-indigo-50 dark:bg-indigo-950 text-indigo-600 rounded-2xl flex items-center justify-center">
                  <Home size={22} />
                </div>
                <h3 className="text-center text-lg font-black text-zinc-900 dark:text-zinc-100">
                  {householdConfirm === "enable"
                    ? "Switch to Household Sources?"
                    : "Switch back to per-profile sources?"}
                </h3>
                <NeedsServer action="change household sources">
                  <p className="text-center text-sm text-zinc-500 dark:text-zinc-400 mt-3 leading-relaxed">
                    {householdConfirm === "enable"
                      ? `Every profile in this account will share one source list, starting from a copy of "${activeProfile?.name ?? "the active"}" profile's current sources. Other profiles' lists are kept in place and will reappear if household mode is turned off later.`
                      : "Each profile's own source list will reappear, exactly as it was before household mode was turned on. Any edits made to the shared household list are not pushed back to per-profile lists."}
                  </p>
                  <div className="mt-6 flex gap-2">
                    <button
                      onClick={() => setHouseholdConfirm(null)}
                      disabled={householdSaving}
                      className="flex-1 px-4 py-3 rounded-2xl border border-zinc-200 dark:border-zinc-800 text-zinc-600 font-bold hover:bg-zinc-50 dark:hover:bg-zinc-900 transition-colors disabled:opacity-50"
                    >
                      Cancel
                    </button>
                    <button
                      onClick={confirmHouseholdToggle}
                      disabled={householdSaving}
                      className="flex-1 px-4 py-3 rounded-2xl bg-indigo-600 text-white font-bold hover:bg-indigo-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
                    >
                      {householdSaving && <Loader2 className="animate-spin" size={16} />}
                      {householdConfirm === "enable" ? "Enable" : "Disable"}
                    </button>
                  </div>
                </NeedsServer>
              </motion.div>
            </motion.div>
          </Portal>
        )}

        {isSourceManagerOpen && (
          <Portal>
            <SourceManager onClose={() => setIsSourceManagerOpen(false)} />
          </Portal>
        )}

        {isDataManagerOpen && (
          <Portal>
            <DataManager onClose={() => setIsDataManagerOpen(false)} />
          </Portal>
        )}

        {isCertificateOpen && certificate && (
          <Portal>
            <CertificatePanel
              certificate={certificate}
              onClose={() => setIsCertificateOpen(false)}
            />
          </Portal>
        )}

        {isDeviceSetupOpen && deviceSetupAddress && (
          <Portal>
            <DeviceSetupPanel
              address={deviceSetupAddress}
              serverName={serverConfig?.serverName ?? null}
              serverBuild={serverBuild}
              hasCertificate={certificate !== null}
              onClose={() => setIsDeviceSetupOpen(false)}
            />
          </Portal>
        )}

        {isAboutOpen && (
          <Portal>
            <motion.div
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => setIsAboutOpen(false)}
              className="fixed inset-0 z-[90] bg-black/40 backdrop-blur-sm flex items-center justify-center px-6"
            >
              <motion.div
                initial={{ y: 20, opacity: 0 }}
                animate={{ y: 0, opacity: 1 }}
                exit={{ y: 20, opacity: 0 }}
                onClick={(e) => e.stopPropagation()}
                className="w-full max-w-sm rounded-3xl bg-white dark:bg-zinc-950 border border-zinc-200 dark:border-zinc-800 shadow-2xl p-6 text-center"
              >
                <div className="w-14 h-14 mx-auto mb-4 bg-indigo-600 rounded-2xl flex items-center justify-center shadow-lg shadow-indigo-200 dark:shadow-none">
                  <Tv size={28} className="text-white" />
                </div>
                {serverConfig?.serverName && (
                  <p className="text-sm font-bold text-zinc-700 dark:text-zinc-200 break-words px-2 mb-1">
                    {serverConfig.serverName}
                  </p>
                )}
                <p className="text-[11px] font-mono text-zinc-500 dark:text-zinc-400 break-all px-2">
                  {window.location.host}
                </p>
                <h3 className="text-lg font-black text-zinc-900 dark:text-zinc-100 tracking-tight mt-3">
                  MyTV Tracker
                </h3>
                <p className="text-xs font-bold text-zinc-400 mt-1 tracking-widest uppercase">
                  v{__APP_VERSION__}
                </p>
                {__APP_BUILD__ && (
                  <p className="text-[11px] font-mono text-zinc-400 dark:text-zinc-500 mt-1 break-all px-2">
                    Build {__APP_BUILD__}
                  </p>
                )}
                <div className="mt-5 space-y-1 text-xs text-zinc-500 dark:text-zinc-400">
                  <p>© 2026 Jeffrey Orlin</p>
                  <p>Licensed under PolyForm Noncommercial 1.0.0</p>
                  {import.meta.env.PROD && (
                    <p>
                      <a
                        href={__APP_NOTICES_URL__}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="underline hover:text-indigo-500"
                      >
                        Third-party licenses
                      </a>
                    </p>
                  )}
                </div>
                <p className="mt-4 text-[10px] text-zinc-400 dark:text-zinc-500 leading-relaxed px-2">
                  This product uses the{" "}
                  <a
                    href="https://www.themoviedb.org/"
                    target="_blank"
                    rel="noopener noreferrer"
                    className="underline hover:text-indigo-500"
                  >
                    TMDB
                  </a>{" "}
                  API but is not endorsed or certified by TMDB. Where-to-watch data is from{" "}
                  <a
                    href="https://www.justwatch.com/"
                    target="_blank"
                    rel="noopener noreferrer"
                    className="underline hover:text-indigo-500"
                  >
                    JustWatch
                  </a>
                  .
                </p>
                {__APP_REPO_URL__ && (
                  <a
                    href={__APP_REPO_URL__}
                    target="_blank"
                    rel="noopener noreferrer"
                    className="mt-6 inline-flex items-center gap-2 px-4 py-2 rounded-xl bg-zinc-100 dark:bg-zinc-800 text-zinc-700 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors text-sm font-bold"
                  >
                    <ExternalLink size={14} />
                    View on GitHub
                  </a>
                )}
                <button
                  onClick={() => setIsAboutOpen(false)}
                  className="block mx-auto mt-5 text-[10px] font-black text-zinc-400 hover:text-zinc-600 dark:hover:text-zinc-200 uppercase tracking-widest"
                >
                  Close
                </button>
              </motion.div>
            </motion.div>
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}

// Handles the top-level tab switching model and global pull-to-refresh.
// Re-mounting the layout component utilizing refreshKey supports the
// pull-to-refresh interaction without doing a hard browser reload.
function Main() {
  const { activeProfile, loading, serverConfig } = useAuth();
  const { refetch, refreshIfDue } = useLibrary();
  const { pendingDotCount, markPendingSeen } = useRecs();
  const { settings, update: updateSettings } = useAccountSettings();

  // Put the server name in the browser tab so tabs open on different
  // servers can be told apart. The default name adds nothing, so keep the
  // plain title for it.
  useEffect(() => {
    const serverName = serverConfig?.serverName?.trim();
    document.title = serverName && serverName !== "MyTV" ? `MyTV · ${serverName}` : "MyTV Tracker";
  }, [serverConfig?.serverName]);
  const [activeTab, setActiveTab] = useState("watch-now");
  const [isAddModalOpen, setIsAddModalOpen] = useState(false);
  const [refreshKey, setRefreshKey] = useState(0);

  const availableTabs = useMemo(() => {
    return [
      "watch-now",
      "library",
      settings.showRecommendations ? "recommendations" : null,
      "settings",
    ].filter(Boolean) as string[];
  }, [settings.showRecommendations]);

  const handleTabChange = (tabId: string) => {
    setActiveTab(tabId);
    setIsAddModalOpen(false);
    // Visiting the Recs tab clears the "you have new recs" dot, even
    // if the user doesn't accept/decline any pending items. New recs
    // arriving after the visit will push the dot back on.
    if (tabId === "recommendations") {
      markPendingSeen();
    }
  };

  const handleSwipeLeft = () => {
    const currentIndex = availableTabs.indexOf(activeTab);
    if (currentIndex < availableTabs.length - 1) {
      handleTabChange(availableTabs[currentIndex + 1]);
    }
  };

  const handleSwipeRight = () => {
    const currentIndex = availableTabs.indexOf(activeTab);
    if (currentIndex > 0) {
      handleTabChange(availableTabs[currentIndex - 1]);
    }
  };

  const handlePullToRefresh = async () => {
    if (!navigator.onLine) {
      // Just a no-op per user request, preventing the spinner from getting stuck
      return;
    }
    // Reloaded before the page starts its new visit, so the order it holds
    // (heldLayout.ts) takes in what other devices changed.
    await refetch();
    setRefreshKey((prev) => prev + 1);
    try {
      await refreshIfDue();
    } catch (e) {
      console.warn("Pull refresh background update failed", e);
    }
  };

  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-zinc-50 dark:bg-zinc-950">
        <motion.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1, repeat: Infinity, ease: "linear" }}
          className="text-indigo-600"
        >
          <Tv size={48} />
        </motion.div>
      </div>
    );
  }

  if (!activeProfile) {
    return (
      <div className="min-h-screen flex flex-col items-center justify-center p-6 bg-zinc-50 dark:bg-zinc-950">
        <motion.div
          initial={{ scale: 0.9, opacity: 0 }}
          animate={{ scale: 1, opacity: 1 }}
          className="w-full max-w-sm"
        >
          <div className="text-center mb-8">
            <div className="w-16 h-16 bg-indigo-600 rounded-3xl flex items-center justify-center mx-auto mb-6 shadow-xl shadow-indigo-200 dark:shadow-none">
              <UserIcon size={32} className="text-white" />
            </div>
            <h1 className="text-3xl font-black tracking-tight mb-2 text-zinc-900 dark:text-white">
              Who's watching?
            </h1>
            <p className="text-zinc-500 font-medium">Select a profile to continue</p>
          </div>
          <LocalProfileManager />
        </motion.div>
      </div>
    );
  }

  return (
    <div className="h-[100svh] bg-zinc-50 dark:bg-zinc-950 max-w-lg mx-auto border-x border-zinc-100 dark:border-zinc-900 shadow-xl relative overflow-hidden flex flex-col">
      <OfflineIndicator />
      <div className="flex-1 overflow-hidden relative">
        <PullToRefresh
          onRefresh={handlePullToRefresh}
          disabled={isAddModalOpen}
          onSwipeLeft={handleSwipeLeft}
          onSwipeRight={handleSwipeRight}
          scrollResetKey={activeTab}
        >
          <AnimatePresence mode="wait">
            <motion.main
              key={`${activeTab}-${refreshKey}`}
              initial={{ opacity: 0, x: 10 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: -10 }}
              transition={{ duration: 0.2 }}
              className="flex-1"
            >
              {activeTab === "watch-now" && <WatchNow onAddClick={() => setIsAddModalOpen(true)} />}
              {activeTab === "library" && <ShowList onAddClick={() => setIsAddModalOpen(true)} />}
              {activeTab === "recommendations" && settings.showRecommendations && <RecList />}
              {activeTab === "settings" && (
                <Settings settings={settings} updateSettings={updateSettings} />
              )}
            </motion.main>
          </AnimatePresence>
        </PullToRefresh>
      </div>

      <Navigation
        activeTab={activeTab}
        onTabChange={handleTabChange}
        showRecommendations={settings.showRecommendations}
        pendingRecommendationsCount={pendingDotCount}
      />

      <AnimatePresence>
        {isAddModalOpen && (
          <Portal>
            <AddShowModal
              isOpen={true}
              onClose={() => setIsAddModalOpen(false)}
              enableAI={settings.enableAI}
            />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}

export default function App() {
  const [appKey, setAppKey] = useState(0);

  useEffect(() => {
    const handleHardRefresh = () => setAppKey((prev) => prev + 1);
    window.addEventListener("mytv-hard-refresh", handleHardRefresh as EventListener);
    return () =>
      window.removeEventListener("mytv-hard-refresh", handleHardRefresh as EventListener);
  }, []);

  return (
    <div key={appKey} className="contents" style={{ display: "contents" }}>
      <ToastProvider>
        <AuthProvider>
          <LibraryProvider>
            <RecsProvider>
              <Main />
            </RecsProvider>
          </LibraryProvider>
        </AuthProvider>
      </ToastProvider>
    </div>
  );
}
