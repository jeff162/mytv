/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState } from "react";
import {
  ChevronLeft,
  LogIn,
  LogOut,
  Loader2,
  Trash2,
  Database,
  AlertTriangle,
  Download,
  Share2,
  ServerCrash,
} from "lucide-react";
import PageHeader from "./PageHeader";
import NeedsServer from "./NeedsServer";
import { api } from "../lib/api";
import { useAuth } from "../lib/AuthContext";
import { useToast } from "../lib/ToastContext";
import { ContactSheet } from "./ContactSheet";
import { parseImportBundle } from "../lib/bundleUtils";
import { todayCalendarDate } from "../lib/utils";

type ExportStrategy = "all" | "shows" | "full" | "recommendations";

// File names follow `mytv-backup[-mdns]-<scope>-<content>-<date>.json`
// where scope is the profile name (per-profile backups) or 'full'
// (full server backup), and content is 'complete' / 'showsonly'.
// The mDNS segment is omitted when no name is configured (Electron,
// auth-required deployments) so the filename stays clean.
function sanitizeForFilename(s: string): string {
  return s.replace(/[^a-zA-Z0-9_]+/g, "-").replace(/^-+|-+$/g, "") || "mytv";
}

function buildBackupFilename(opts: {
  mdnsName: string | null | undefined;
  scope: string;
  content: "complete" | "showsonly";
}): string {
  const date = todayCalendarDate();
  const segments = ["mytv-backup"];
  if (opts.mdnsName) segments.push(sanitizeForFilename(opts.mdnsName));
  segments.push(sanitizeForFilename(opts.scope));
  segments.push(opts.content);
  segments.push(date);
  return segments.join("-") + ".json";
}

export default function DataManager({ onClose }: { onClose: () => void }) {
  const { activeProfile, serverConfig } = useAuth();
  const toast = useToast();
  const [exporting, setExporting] = useState(false);
  const [importing, setImporting] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [showContacts, setShowContacts] = useState(false);
  const [contactAddContext, setContactAddContext] = useState<
    { name: string; profileId: string; secret?: string } | undefined
  >(undefined);
  const fileInputRef = React.useRef<HTMLInputElement>(null);

  const [exportStrategyModal, setExportStrategyModal] = useState(false);
  const [exportStrategy, setExportStrategy] = useState<ExportStrategy>("all");

  const executeExport = async () => {
    setExporting(true);
    setExportStrategyModal(false);
    try {
      let data;
      let filename;

      if (exportStrategy === "recommendations") {
        data = await api.exportRecommendations();
        filename = `mytv-recommendations-${todayCalendarDate()}.json`;
      } else {
        data = await api.exportData(exportStrategy);
        // Filename pattern: scope = profile name for per-profile
        // backups, literal 'full' for the server-wide backup.
        // Content = 'showsonly' for shows-only, 'complete' for the
        // other two (the full server backup is conceptually a
        // multi-profile complete snapshot).
        const scope = exportStrategy === "full" ? "full" : (activeProfile?.name ?? "profile");
        const content = exportStrategy === "shows" ? "showsonly" : "complete";
        filename = buildBackupFilename({ mdnsName: serverConfig?.mdnsName, scope, content });
      }

      const jsonStr = JSON.stringify(data, null, 2)
        .replace(/\u2028/g, "\\u2028")
        .replace(/\u2029/g, "\\u2029");
      const blob = new Blob([jsonStr], { type: "application/json" });
      const file = new File([blob], filename, { type: "application/json" });

      if (navigator.canShare && navigator.canShare({ files: [file] })) {
        try {
          await navigator.share({
            title: "MyTV Export",
            files: [file],
          });
          return;
        } catch (err: any) {
          if (err.name === "AbortError") return;
          console.error("Error sharing, falling back to download", err);
        }
      }

      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = filename;
      a.click();
      URL.revokeObjectURL(url);
    } catch (e: any) {
      toast.error("Failed to export data: " + e.message);
    } finally {
      setExporting(false);
    }
  };

  const [parsedData, setParsedData] = useState<any>(null);
  const [importStrategyModal, setImportStrategyModal] = useState(false);
  const [importStrategy, setImportStrategy] = useState<"replace" | "additive" | "recommendations">(
    "additive",
  );
  const [importRecommenderName, setImportRecommenderName] = useState<string>("");
  // Pre-flight warning for a full backup whose embedded instanceId
  // doesn't match this server's: a Replace with it gives this server a
  // new id (see server/instance.ts for the policy). A profile backup
  // never changes the id, so it gets no warning.
  const [guidWarning, setGuidWarning] = useState<{ data: any } | null>(null);
  // Two-tap confirm for the most destructive combo: full backup +
  // replace strategy = server-wide nuke. Reset whenever the modal
  // opens or strategy changes.
  const [confirmingDestructive, setConfirmingDestructive] = useState(false);

  const isBackupType = (t?: string) =>
    t === "mytv-backup-shows" || t === "mytv-backup-all" || t === "mytv-backup-full";
  const incomingIsFull = parsedData?.type === "mytv-backup-full";
  const isDestructiveImport = incomingIsFull && importStrategy === "replace";

  // Reset the destructive-confirm whenever the user changes their
  // mind about the strategy or closes the modal.
  React.useEffect(() => {
    setConfirmingDestructive(false);
  }, [importStrategy, importStrategyModal]);

  // Hand a parsed bundle off to the right next-step UI: friend
  // invites open the contact sheet, recommendation files are
  // bounced to the Recommendations page, anything resembling a
  // backup (shows / all / full) goes through the GUID-mismatch
  // pre-check and then the strategy modal.
  const routeParsedBundle = (data: any) => {
    if (data.type === "mytv-friend-invite") {
      setContactAddContext({
        name: data.name || "",
        profileId: data.profileId || "",
        secret: data.secret || "",
      });
      setShowContacts(true);
      return;
    }
    if (data.type === "mytv-recommendations-file" || data.v === 1) {
      toast.error("Recommendation files are now handled on the Recommendations page.");
      return;
    }
    if (isBackupType(data.type) || (!data.type && Array.isArray(data.shows))) {
      // Refuse a backup the server will refuse, before asking how to
      // import it. The server checks again, including the oldest format
      // it accepts, so this only covers what the config tells us.
      const newestFormat = serverConfig?.backupFormat;
      if (typeof newestFormat === "number") {
        if (data.backupFormat === undefined) {
          toast.error("This backup is from an older version of MyTV and can't be restored.");
          return;
        }
        if (typeof data.backupFormat === "number" && data.backupFormat > newestFormat) {
          toast.error(
            "This backup was made by a newer version of MyTV. Update MyTV to restore it.",
          );
          return;
        }
      }
      // A full backup with a mismatched instanceId came from a
      // different MyTV install, and a Replace with it makes this server
      // a new system. Confirm before proceeding.
      const localId = serverConfig?.instanceId;
      const incomingId = typeof data.instanceId === "string" ? data.instanceId : undefined;
      const mismatched =
        data.type === "mytv-backup-full" && !!localId && !!incomingId && localId !== incomingId;
      if (mismatched) {
        setGuidWarning({ data });
      } else {
        setParsedData(data);
        // Default strategy: full backups skew toward replace
        // (the user is actively rebuilding); per-profile skews
        // toward additive (they're more often topping off).
        setImportStrategy(data.type === "mytv-backup-full" ? "replace" : "additive");
        setImportStrategyModal(true);
      }
      return;
    }
    // Legacy / un-typed fallback — same path as before.
    setParsedData(data);
    setImportStrategyModal(true);
  };

  const handleImportData = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;

    const reader = new FileReader();
    reader.onload = async (e) => {
      try {
        const textData = e.target?.result as string;
        const data = parseImportBundle(textData);
        if (!data) {
          throw new Error("Invalid file format. Could not parse MyTV Bundle or JSON.");
        }
        routeParsedBundle(data);
      } catch (err: any) {
        toast.error("Failed to parse file: " + err.message);
      } finally {
        if (fileInputRef.current) {
          fileInputRef.current.value = "";
        }
      }
    };
    reader.readAsText(file);
  };

  const proceedPastGuidWarning = () => {
    if (!guidWarning) return;
    const data = guidWarning.data;
    setGuidWarning(null);
    setParsedData(data);
    setImportStrategy(data.type === "mytv-backup-full" ? "replace" : "additive");
    setImportStrategyModal(true);
  };

  const executeImport = async () => {
    if (!parsedData) return;
    // Two-tap guard for full + replace. The user has clicked
    // Import once; require a second tap on the now-red button to
    // actually wipe the database.
    if (isDestructiveImport && !confirmingDestructive) {
      setConfirmingDestructive(true);
      return;
    }
    setImporting(true);
    setImportStrategyModal(false);
    setConfirmingDestructive(false);

    try {
      const res = await api.importData(parsedData, {
        strategy: importStrategy,
        recommenderName: importRecommenderName || "Imported Data",
      });
      if (res.success) {
        toast.success(
          res.instanceChanged
            ? "Full server backup restored. This server is now a new system, so devices ask before switching to it. Refreshing…"
            : incomingIsFull
              ? "Full server backup restored. Refreshing…"
              : "Import complete. Updating UI…",
        );
        window.dispatchEvent(new CustomEvent("mytv-hard-refresh"));
      } else {
        toast.error("Import failed: " + (res.error || "Unknown error"));
      }
    } catch (err: any) {
      toast.error("Failed to import file: " + err.message);
    } finally {
      setImporting(false);
      setParsedData(null);
    }
  };

  const handleClearData = async (e?: React.MouseEvent | React.TouchEvent) => {
    if (e) e.stopPropagation();

    if (!confirmDelete) {
      setConfirmDelete(true);
      return;
    }

    setDeleting(true);
    try {
      await api.clearData();
      // Wait briefly, then reload
      setTimeout(() => window.dispatchEvent(new CustomEvent("mytv-hard-refresh")), 500);
    } catch (err: any) {
      toast.error("Failed to clear data: " + err.message);
      setDeleting(false);
    }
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
        title="Manage Data"
        subtitle="Import, export, or delete your data"
      />

      <div className="flex-1 p-6 space-y-8 overflow-y-auto">
        {/* Every action here runs on the server: a backup or delete saved
            for later would act long after the user was told it was done. */}
        <NeedsServer action="import, export or delete data">
          <section>
            <div className="flex items-center gap-3 mb-4">
              <div className="p-2 bg-indigo-50 dark:bg-indigo-950 text-indigo-600 rounded-lg">
                <Database size={20} />
              </div>
              <h2 className="text-sm font-bold text-zinc-800 dark:text-zinc-200">
                Import & Export
              </h2>
            </div>
            <p className="text-sm text-zinc-500 mb-6 leading-relaxed">
              Save your view of MyTV — shows, sources, friends, settings — to a file, or restore
              from a previous backup. A Full Server Backup option is also available for capturing
              every profile on this server.
            </p>

            <div className="flex flex-col gap-3">
              <button
                onClick={() => setExportStrategyModal(true)}
                disabled={exporting}
                className="w-full flex items-center justify-center gap-2 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors disabled:opacity-50"
              >
                {exporting ? (
                  <Loader2 className="animate-spin" size={18} />
                ) : (
                  <div className="rotate-90">
                    <LogIn size={18} />
                  </div>
                )}
                Export Data
              </button>
              <button
                onClick={() => fileInputRef.current?.click()}
                disabled={importing}
                className="w-full flex items-center justify-center gap-2 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 py-4 rounded-2xl font-bold text-zinc-700 dark:text-zinc-300 hover:bg-zinc-50 dark:hover:bg-zinc-800 transition-colors disabled:opacity-50"
              >
                {importing ? (
                  <Loader2 className="animate-spin" size={18} />
                ) : (
                  <div className="relative -rotate-90">
                    <LogIn size={18} />
                  </div>
                )}
                Import Data
              </button>
              <input
                id="data-manager-import-file"
                name="data-manager-import-file"
                aria-label="Choose backup file to import"
                type="file"
                ref={fileInputRef}
                className="hidden"
                accept=".json"
                onChange={handleImportData}
              />
            </div>
          </section>

          <section>
            <div className="flex items-center gap-3 mb-4">
              <div className="p-2 bg-red-50 dark:bg-red-950 text-red-600 rounded-lg">
                <AlertTriangle size={20} />
              </div>
              <h2 className="text-sm font-bold text-red-600 dark:text-red-400">Danger Zone</h2>
            </div>
            <p className="text-sm text-zinc-500 mb-6 leading-relaxed">
              Permanently delete this profile's data (shows, sources, recommendations, network
              preferences, friends). Other profiles on this server are unaffected. This cannot be
              undone unless you have an exported backup.
            </p>

            <button
              onClick={handleClearData}
              disabled={deleting}
              className={`w-full flex items-center justify-center gap-2 py-4 rounded-2xl font-bold transition-all disabled:opacity-50 ${
                confirmDelete
                  ? "bg-red-600 text-white border border-red-600"
                  : "bg-red-50 dark:bg-red-950/30 border border-red-200 dark:border-red-900 text-red-600 dark:text-red-400 hover:bg-red-100 dark:hover:bg-red-950/50"
              }`}
            >
              {deleting ? <Loader2 className="animate-spin" size={18} /> : <Trash2 size={18} />}
              {confirmDelete ? "Tap again to confirm" : "Delete All My Data"}
            </button>
          </section>
        </NeedsServer>
      </div>

      {importStrategyModal && (
        <div className="fixed inset-0 z-[90] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-zinc-900 rounded-3xl max-w-md w-full shadow-2xl overflow-hidden animate-in fade-in zoom-in-95 duration-200">
            <div className="p-6">
              <h3 className="text-xl font-black text-zinc-900 dark:text-zinc-100 mb-2">
                Import Strategy
              </h3>
              <p className="text-sm text-zinc-500 mb-6">
                {incomingIsFull ? (
                  <>
                    You are about to import a{" "}
                    <span className="font-bold text-indigo-600 dark:text-indigo-400">
                      full server backup
                    </span>{" "}
                    covering{" "}
                    <span className="font-bold text-indigo-600 dark:text-indigo-400">
                      {parsedData?.profiles?.length || 0}
                    </span>{" "}
                    profile(s) and{" "}
                    <span className="font-bold text-indigo-600 dark:text-indigo-400">
                      {parsedData?.shows?.length || 0}
                    </span>{" "}
                    shows. How would you like to handle it?
                  </>
                ) : (
                  <>
                    You are about to import{" "}
                    <span className="font-bold text-indigo-600 dark:text-indigo-400">
                      {parsedData?.shows?.length || 0}
                    </span>{" "}
                    shows. How would you like to handle this data?
                  </>
                )}
              </p>

              <div className="space-y-3">
                <label
                  className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${importStrategy === "replace" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                >
                  <input
                    type="radio"
                    name="strategy"
                    value="replace"
                    checked={importStrategy === "replace"}
                    onChange={() => setImportStrategy("replace")}
                    className="mt-1"
                  />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                      Replace (Erase & Import)
                    </div>
                    <div className="text-xs text-zinc-500 mt-1">
                      {incomingIsFull
                        ? "Wipe every profile and every account-scoped table on this server, then restore from the backup. Cannot be undone."
                        : "Erase this profile’s existing data and use the backup as the source of truth."}
                    </div>
                  </div>
                </label>

                <label
                  className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${importStrategy === "additive" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                >
                  <input
                    type="radio"
                    name="strategy"
                    value="additive"
                    checked={importStrategy === "additive"}
                    onChange={() => setImportStrategy("additive")}
                    className="mt-1"
                  />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                      Merge & Update
                    </div>
                    <div className="text-xs text-zinc-500 mt-1">
                      {incomingIsFull
                        ? "For each profile in the backup matched by id: add missing shows / sources / recommendations, prefer newer watch state. Profiles not on this server are created. Existing target settings and rows always win on conflict."
                        : "Add shows missing from your library. Update existing shows if the backup has more recent watch progress."}
                    </div>
                  </div>
                </label>

                {!incomingIsFull && (
                  <label
                    className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${importStrategy === "recommendations" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                  >
                    <input
                      type="radio"
                      name="strategy"
                      value="recommendations"
                      checked={importStrategy === "recommendations"}
                      onChange={() => setImportStrategy("recommendations")}
                      className="mt-1"
                    />
                    <div>
                      <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                        Import as Recommendations
                      </div>
                      <div className="text-xs text-zinc-500 mt-1">
                        Import shows that don't match your library as recommendations.
                      </div>
                    </div>
                  </label>
                )}
              </div>

              {importStrategy === "recommendations" && !incomingIsFull && (
                <div className="mt-4">
                  <label
                    htmlFor="data-manager-recommender-name"
                    className="block text-xs font-bold text-zinc-700 dark:text-zinc-300 mb-2 uppercase tracking-wider"
                  >
                    Recommender Name{" "}
                    <span className="text-zinc-400 font-normal opacity-70">(Optional)</span>
                  </label>
                  <input
                    id="data-manager-recommender-name"
                    name="data-manager-recommender-name"
                    type="text"
                    value={importRecommenderName}
                    onChange={(e) => setImportRecommenderName(e.target.value)}
                    placeholder="e.g. Backup, John Doe"
                    className="w-full bg-zinc-100 dark:bg-zinc-800 text-zinc-900 dark:text-zinc-100 placeholder-zinc-400 dark:placeholder-zinc-500 rounded-xl px-4 py-3 outline-none focus:ring-2 focus:ring-indigo-500 transition-all font-medium text-sm"
                  />
                </div>
              )}

              {isDestructiveImport && (
                <div className="mt-4 flex items-start gap-2 rounded-xl border border-red-200 dark:border-red-900 bg-red-50 dark:bg-red-950/30 p-3 text-xs text-red-700 dark:text-red-300">
                  <AlertTriangle size={14} className="mt-0.5 shrink-0" />
                  <span>
                    This will erase every profile's data on this server before restoring. The button
                    below will require a second tap to confirm.
                  </span>
                </div>
              )}
            </div>
            <div className="p-4 bg-zinc-50 dark:bg-zinc-800/50 flex justify-end gap-3 rounded-b-3xl border-t border-zinc-100 dark:border-zinc-800">
              <button
                onClick={() => setImportStrategyModal(false)}
                className="px-5 py-2.5 rounded-xl font-bold text-zinc-600 dark:text-zinc-400 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
              >
                Cancel
              </button>
              <button
                onClick={executeImport}
                disabled={importing}
                className={`px-5 py-2.5 rounded-xl font-bold text-white shadow-sm transition-all disabled:opacity-50 flex items-center gap-2 ${
                  isDestructiveImport && confirmingDestructive
                    ? "bg-red-600 hover:bg-red-700"
                    : isDestructiveImport
                      ? "bg-red-500 hover:bg-red-600"
                      : "bg-indigo-600 hover:bg-indigo-700"
                }`}
              >
                {importing && <Loader2 className="animate-spin" size={16} />}
                {isDestructiveImport
                  ? confirmingDestructive
                    ? "Tap again to wipe & restore"
                    : "Erase server and restore"
                  : "Import Now"}
              </button>
            </div>
          </div>
        </div>
      )}

      {guidWarning && (
        <div className="fixed inset-0 z-[95] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-zinc-900 rounded-3xl max-w-md w-full shadow-2xl overflow-hidden animate-in fade-in zoom-in-95 duration-200">
            <div className="p-6">
              <div className="w-12 h-12 mx-auto mb-4 bg-amber-100 dark:bg-amber-950/40 text-amber-600 rounded-2xl flex items-center justify-center">
                <ServerCrash size={22} />
              </div>
              <h3 className="text-center text-xl font-black text-zinc-900 dark:text-zinc-100 mb-2">
                Backup is from a different MyTV install
              </h3>
              <p className="text-sm text-zinc-500 dark:text-zinc-400 leading-relaxed text-center">
                The instance ID embedded in this backup doesn't match this server's. That usually
                means it came from another MyTV instance — different machine, different database
                file, or both.
              </p>
              <p className="text-sm text-zinc-500 dark:text-zinc-400 leading-relaxed text-center mt-3">
                Replace makes this server a new MyTV system with a new ID, because it will hold the
                backup's data; devices that use it ask before switching. Merge & Update keeps this
                server's ID.
              </p>
              <div className="mt-4 grid grid-cols-2 gap-3 text-[10px] font-mono">
                <div className="rounded-xl border border-zinc-200 dark:border-zinc-800 p-3">
                  <div className="font-black uppercase tracking-widest text-zinc-400 mb-1">
                    This server
                  </div>
                  {(serverConfig?.serverName || serverConfig?.mdnsName) && (
                    <div className="font-sans font-bold text-xs text-zinc-700 dark:text-zinc-200 break-words mb-1">
                      {[
                        serverConfig?.serverName,
                        serverConfig?.mdnsName && `${serverConfig.mdnsName}.local`,
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </div>
                  )}
                  <div className="break-all text-zinc-600 dark:text-zinc-300">
                    {serverConfig?.instanceId ?? "—"}
                  </div>
                </div>
                <div className="rounded-xl border border-zinc-200 dark:border-zinc-800 p-3">
                  <div className="font-black uppercase tracking-widest text-zinc-400 mb-1">
                    Backup
                  </div>
                  {(guidWarning.data?.serverName || guidWarning.data?.mdnsName) && (
                    <div className="font-sans font-bold text-xs text-zinc-700 dark:text-zinc-200 break-words mb-1">
                      {[
                        guidWarning.data?.serverName,
                        guidWarning.data?.mdnsName && `${guidWarning.data.mdnsName}.local`,
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </div>
                  )}
                  <div className="break-all text-zinc-600 dark:text-zinc-300">
                    {guidWarning.data?.instanceId ?? "—"}
                  </div>
                </div>
              </div>
            </div>
            <div className="p-4 bg-zinc-50 dark:bg-zinc-800/50 flex justify-end gap-3 rounded-b-3xl border-t border-zinc-100 dark:border-zinc-800">
              <button
                onClick={() => setGuidWarning(null)}
                className="px-5 py-2.5 rounded-xl font-bold text-zinc-600 dark:text-zinc-400 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
              >
                Cancel
              </button>
              <button
                onClick={proceedPastGuidWarning}
                className="px-5 py-2.5 rounded-xl font-bold bg-indigo-600 hover:bg-indigo-700 text-white shadow-sm transition-all"
              >
                Continue
              </button>
            </div>
          </div>
        </div>
      )}

      {exportStrategyModal && (
        <div className="fixed inset-0 z-[90] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
          <div className="bg-white dark:bg-zinc-900 rounded-3xl max-w-md w-full shadow-2xl overflow-hidden animate-in fade-in zoom-in-95 duration-200">
            <div className="p-6">
              <h3 className="text-xl font-black text-zinc-900 dark:text-zinc-100 mb-2">
                Export Options
              </h3>
              <p className="text-sm text-zinc-500 mb-6">Choose what data you'd like to export.</p>

              <div className="space-y-3">
                <label
                  className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === "all" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                >
                  <input
                    type="radio"
                    name="exportStrategy"
                    value="all"
                    checked={exportStrategy === "all"}
                    onChange={() => setExportStrategy("all")}
                    className="mt-1"
                  />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                      Profile Backup
                    </div>
                    <div className="text-xs text-zinc-500 mt-1">
                      This profile's shows, sources, settings, friends, and network preferences.
                      Ideal for moving this profile to a new device or restoring after data loss.
                    </div>
                  </div>
                </label>

                <label
                  className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === "shows" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                >
                  <input
                    type="radio"
                    name="exportStrategy"
                    value="shows"
                    checked={exportStrategy === "shows"}
                    onChange={() => setExportStrategy("shows")}
                    className="mt-1"
                  />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                      Shows-Only Backup
                    </div>
                    <div className="text-xs text-zinc-500 mt-1">
                      This profile's show watch state only. Restoring leaves your sources, friends,
                      and settings untouched.
                    </div>
                  </div>
                </label>

                <label
                  className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === "full" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                >
                  <input
                    type="radio"
                    name="exportStrategy"
                    value="full"
                    checked={exportStrategy === "full"}
                    onChange={() => setExportStrategy("full")}
                    className="mt-1"
                  />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                      Full Server Backup
                    </div>
                    <div className="text-xs text-zinc-500 mt-1">
                      Every profile on this server plus all account-scoped data. The in-app
                      equivalent of copying the SQLite database file.
                    </div>
                  </div>
                </label>

                <label
                  className={`flex gap-3 p-4 rounded-xl border cursor-pointer transition-colors ${exportStrategy === "recommendations" ? "border-indigo-500 bg-indigo-50 dark:bg-indigo-500/10" : "border-zinc-200 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50"}`}
                >
                  <input
                    type="radio"
                    name="exportStrategy"
                    value="recommendations"
                    checked={exportStrategy === "recommendations"}
                    onChange={() => setExportStrategy("recommendations")}
                    className="mt-1"
                  />
                  <div>
                    <div className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                      Export as Recommendations
                    </div>
                    <div className="text-xs text-zinc-500 mt-1">
                      Export an encrypted bundle of your shows, which you can share directly with
                      friends in your Friend Network!
                    </div>
                  </div>
                </label>
              </div>
            </div>
            <div className="p-4 bg-zinc-50 dark:bg-zinc-800/50 flex justify-end gap-3 rounded-b-3xl border-t border-zinc-100 dark:border-zinc-800">
              <button
                onClick={() => setExportStrategyModal(false)}
                className="px-5 py-2.5 rounded-xl font-bold text-zinc-600 dark:text-zinc-400 hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
              >
                Cancel
              </button>
              <button
                onClick={executeExport}
                disabled={exporting}
                className="px-5 py-2.5 rounded-xl font-bold bg-indigo-600 hover:bg-indigo-700 text-white shadow-sm transition-all disabled:opacity-50 flex items-center gap-2"
              >
                {exporting && <Loader2 className="animate-spin" size={16} />}
                Export Now
              </button>
            </div>
          </div>
        </div>
      )}
      <ContactSheet
        isOpen={showContacts}
        onClose={() => setShowContacts(false)}
        initialAddContext={contactAddContext}
      />
    </div>
  );
}
