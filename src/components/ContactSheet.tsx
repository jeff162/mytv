/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import React, { useState, useEffect } from "react";
import { motion, AnimatePresence } from "motion/react";
import PageHeader from "./PageHeader";
import {
  X,
  UserPlus,
  Trash2,
  Key,
  Copy,
  Check,
  Users,
  Info,
  ChevronRight,
  ClipboardPaste,
  Edit3,
} from "lucide-react";
import { api, ServerUnreachableError } from "../lib/api";
import { IMPORT_NEEDS_SERVER, IMPORT_OFFLINE_NOTE, OfflineNote } from "./NeedsServer";
import { useServerCheck } from "../lib/useServerReachable";
import { useAuth } from "../lib/AuthContext";
import { useRecs } from "../lib/RecsContext";
import LinkToFriendDialog, { textRecommendersNamed } from "./LinkToFriendDialog";
import { cn } from "../lib/utils";
import { importPreviewParts, joinPhrases, parseImportBundle } from "../lib/bundleUtils";
import type { Contact } from "../lib/types";
import { MediaTypeBadge } from "./MediaType";
import { FRIEND_SECRET_REQUIRED, unreadableCodeStep } from "../lib/friendSecret";

export const ContactSheet = ({
  isOpen,
  onClose,
  initialAddContext,
}: {
  isOpen: boolean;
  onClose: () => void;
  initialAddContext?: { name: string; profileId: string; secret?: string };
}) => {
  const { activeProfile } = useAuth();
  const {
    contacts,
    recommenders,
    addContact: ctxAddContact,
    updateContact: ctxUpdateContact,
    deleteContact: ctxDeleteContact,
  } = useRecs();
  const [suggestions, setSuggestions] = useState<string[]>([]);
  // A friend just added whose name shows as text on other shows: the user
  // is asked which of those mean this friend.
  const [linkOffer, setLinkOffer] = useState<Contact | null>(null);
  const [loading, setLoading] = useState(false);
  const [copied, setCopied] = useState<string | null>(null);
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editName, setEditName] = useState("");
  const [error, setError] = useState<string | null>(null);

  // Add Friend Form
  const [isAdding, setIsAdding] = useState(!!initialAddContext);
  const [isImporting, setIsImporting] = useState(false);
  const importCheck = useServerCheck(isImporting);
  const [importPayload, setImportPayload] = useState("");
  const [previewData, setPreviewData] = useState<any>(null);
  const [newName, setNewName] = useState(initialAddContext?.name || "");
  const [newProfileId, setNewProfileId] = useState(initialAddContext?.profileId || "");
  const [newSecret, setNewSecret] = useState(initialAddContext?.secret || "");

  useEffect(() => {
    if (initialAddContext) {
      setIsAdding(true);
      setNewName(initialAddContext.name);
      setNewProfileId(initialAddContext.profileId);
      setNewSecret(initialAddContext.secret || "");
    }
  }, [initialAddContext]);

  const formRef = React.useRef<HTMLFormElement>(null);
  const inputRef = React.useRef<HTMLInputElement>(null);
  const scrollContainerRef = React.useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (isAdding || isImporting) {
      // 300ms is the standard animation duration. Wait until it's finished to calculate layout and scroll.
      setTimeout(() => {
        // Focus first, but tell the browser NOT to auto-scroll.
        // Auto-scrolling only brings the focused input into view, hiding the rest of the form.
        if (isAdding) {
          const isIOS = /iPad|iPhone|iPod/.test(navigator.userAgent) && !(window as any).MSStream;
          if (!isIOS) {
            inputRef.current?.focus({ preventScroll: true });
          }
        }

        // Now safely scroll the entire container to the bottom so the whole form is visible
        if (scrollContainerRef.current) {
          scrollContainerRef.current.scrollTo({
            top: scrollContainerRef.current.scrollHeight,
            behavior: "smooth",
          });
        }
      }, 350);
    }
  }, [isAdding, isImporting]);

  // The profile's share secret, kept on the server with the profile.
  // Empty until loaded, which keeps the invite buttons disabled.
  const [mySecret, setMySecret] = useState("");
  useEffect(() => {
    setMySecret("");
    if (!isOpen || !activeProfile?.id) return;
    let cancelled = false;
    api
      .getShareSecret(activeProfile.id)
      .then(({ shareSecret }) => {
        if (!cancelled) setMySecret(shareSecret);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [isOpen, activeProfile?.id]);

  useEffect(() => {
    if (isOpen) {
      // Contacts come from RecsContext; we only fetch the
      // "suggested names" list (free-text recommender names from the
      // recs table that don't yet have a matching contact). That one
      // is read-only and only needed inside this sheet, so it stays
      // local.
      fetchSuggestions();
    } else {
      setIsAdding(false);
      setIsImporting(false);
      setPreviewData(null);
      setNewName("");
      setNewProfileId("");
      setNewSecret("");
      setError(null);
    }
  }, [isOpen]);

  const fetchSuggestions = async () => {
    try {
      const suggData = await api.getContactSuggestions();
      setSuggestions(suggData);
    } catch (e) {}
  };

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newName) return;
    setError(null);

    if (activeProfile?.id && newProfileId && activeProfile.id === newProfileId) {
      setError("You cannot add yourself to your friend network.");
      return;
    }

    // A share code from this friend opens only with their secret.
    if (newProfileId.trim() && !newSecret.trim()) {
      setError(FRIEND_SECRET_REQUIRED);
      return;
    }

    const existingByProfile = newProfileId
      ? contacts.find((c) => c.friendProfileId === newProfileId)
      : undefined;
    const normalizedNewSecret = (newSecret || "").trim();
    const normalizedExistingSecret = existingByProfile
      ? (existingByProfile.secret || "").trim()
      : "";

    if (existingByProfile && normalizedExistingSecret === normalizedNewSecret) {
      setError(`${existingByProfile.name} is already in your Friend Network!`);
      return;
    }

    setLoading(true);
    try {
      if (existingByProfile && existingByProfile.secret !== newSecret) {
        await ctxDeleteContact(existingByProfile.id);
      }
      const created = await ctxAddContact({
        name: newName,
        friendProfileId: newProfileId || null,
        secret: newSecret || null,
      });
      if (!created) throw new Error("Failed to add friend");
      if (textRecommendersNamed(recommenders, created.name).length > 0) setLinkOffer(created);
      setError(null);
      setNewName("");
      setNewProfileId("");
      setNewSecret("");
      setIsAdding(false);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Failed to add friend");
    } finally {
      setLoading(false);
    }
  };

  const handleDelete = async (id: string) => {
    try {
      await ctxDeleteContact(id);
    } catch (e) {}
  };

  const beginEdit = (c: Contact) => {
    setEditingId(c.id);
    setEditName(c.name);
    setDeletingId(null);
  };

  const cancelEdit = () => {
    setEditingId(null);
    setEditName("");
  };

  const commitEdit = async () => {
    if (!editingId) return;
    const trimmed = editName.trim();
    const original = contacts.find((c) => c.id === editingId);
    if (!trimmed || (original && trimmed === original.name)) {
      cancelEdit();
      return;
    }
    try {
      await ctxUpdateContact(editingId, { name: trimmed });
      cancelEdit();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Failed to rename friend");
    }
  };

  const copyToClipboard = async (text: string, type: string) => {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
      } else {
        const textArea = document.createElement("textarea");
        textArea.value = text;
        // Avoid scrolling
        textArea.style.top = "0";
        textArea.style.left = "0";
        textArea.style.position = "fixed";

        document.body.appendChild(textArea);
        textArea.focus();
        textArea.select();

        try {
          document.execCommand("copy");
        } catch (err) {
          console.error("Failed to copy via execCommand", err);
        }

        document.body.removeChild(textArea);
      }
      setCopied(type);
      setTimeout(() => setCopied(null), 2000);
    } catch (e) {
      console.error("Failed to copy", e);
    }
  };

  const handleImportSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!importPayload.trim()) return;
    setError(null);

    try {
      const parsedData = parseImportBundle(importPayload.trim());
      if (!parsedData || !parsedData.type) {
        setError("No valid MyTV bundle found.");
        return;
      }
      if (parsedData.type === "mytv-friend-invite") {
        setIsImporting(false);
        setImportPayload("");
        setIsAdding(true);
        setNewName(parsedData.name || "");
        setNewProfileId(parsedData.profileId || "");
        setNewSecret(parsedData.secret || "");
      } else if (parsedData.type === "mytv-recommendations-file") {
        const friendName = parsedData.senderName || "Anonymous";
        setLoading(true);
        try {
          // Dry run first to show preview
          const res = await api.importShareBundle(parsedData, true);
          if (res.preview) {
            setPreviewData({
              parsedData,
              count: res.showsCount,
              newCount: res.newCount,
              receivedBeforeCount: res.receivedBeforeCount,
              duplicateCount: res.duplicateCount,
              from: res.from,
              shows: res.shows,
            });
          } else {
            setError("Failed to analyze bundle.");
          }
        } catch (err: any) {
          if (err.unrecognizedProfileId || err.missingSecret) {
            const step = await unreadableCodeStep({
              name: err.senderName || friendName,
              profileId: err.unrecognizedProfileId || err.friendProfileId || parsedData.senderId,
              alreadyFriend: !!err.missingSecret,
            });
            if (step.kind === "addFriend") {
              setIsImporting(false);
              // The pasted code stays, so it can be imported once the
              // friend is saved.
              setIsAdding(true);
              setNewName(step.draft.name);
              setNewProfileId(step.draft.profileId);
              setNewSecret(step.draft.secret);
            } else if (step.kind === "error") {
              setError(step.message);
            }
          } else if (err instanceof ServerUnreachableError) {
            setError(IMPORT_NEEDS_SERVER);
          } else {
            setError("Failed to import file: " + (err.message || "Unknown error"));
          }
        } finally {
          setLoading(false);
        }
      } else {
        setError(
          "This bundle type is not supported here. Go to Settings > Manage Data to import backups.",
        );
      }
    } catch (e) {
      setError("Invalid format. Paste a valid MyTV bundle.");
    }
  };

  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const handleConfirmPreviewInfo = async () => {
    if (!previewData?.parsedData) return;
    setLoading(true);
    try {
      const res = await api.importShareBundle(previewData.parsedData, false);
      setIsImporting(false);
      setImportPayload("");
      setPreviewData(null);
      setSuccessMsg(
        `Successfully imported ${res.count || 0} recommendation${res.count === 1 ? "" : "s"} from ${res.from || "friend"}!`,
      );
      setTimeout(() => setSuccessMsg(null), 3000);
      window.dispatchEvent(new CustomEvent("mytv-hard-refresh"));
    } catch (e: any) {
      setError(
        e instanceof ServerUnreachableError
          ? IMPORT_NEEDS_SERVER
          : e.message || "Failed to commit import.",
      );
    } finally {
      setLoading(false);
    }
  };

  const copyInvite = () => {
    const inviteObj = {
      type: "mytv-friend-invite",
      name: activeProfile?.name || "A Friend",
      profileId: activeProfile?.id,
      secret: mySecret,
    };

    // Encode the invite object, treating characters as utf-8 safely in browser
    const jsonStr = JSON.stringify(inviteObj);
    const b64 = btoa(unescape(encodeURIComponent(jsonStr)));
    const invite = `-----BEGIN MYTV BUNDLE-----\n${b64}\n-----END MYTV BUNDLE-----`;

    copyToClipboard(invite, "invite");
  };

  if (!isOpen) return null;

  return (
    <div className="fixed inset-0 z-[100] flex items-end sm:items-center justify-center p-4 bg-black/60 backdrop-blur-sm">
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        className="w-full max-w-lg bg-white dark:bg-zinc-900 rounded-3xl shadow-2xl border border-zinc-200 dark:border-zinc-800 max-h-[85vh] flex flex-col overflow-hidden"
      >
        <div className="p-5 flex flex-col min-h-0 overflow-hidden">
          <PageHeader
            title="Friend Network"
            subtitle="Connect to share recommendations"
            rightContent={
              <button
                onClick={onClose}
                className="p-2 hover:bg-zinc-100 dark:hover:bg-zinc-800 rounded-full transition-colors"
              >
                <X size={20} className="text-zinc-400" />
              </button>
            }
          />

          {successMsg && (
            <div className="mb-4 bg-green-50 dark:bg-green-950/30 text-green-600 dark:text-green-400 p-3 rounded-xl text-xs font-medium border border-green-200 dark:border-green-900/50 flex items-start gap-2 shrink-0">
              <Check size={14} className="mt-0.5 shrink-0" />
              <p>{successMsg}</p>
            </div>
          )}

          <div ref={scrollContainerRef} className="flex-1 overflow-y-auto min-h-0 space-y-8 pr-1">
            {/* My Info */}
            <section className="bg-indigo-50 dark:bg-indigo-950/20 rounded-2xl p-4 border border-indigo-100 dark:border-indigo-900/50">
              <h3 className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase tracking-widest mb-3 flex items-center gap-2">
                <Info size={12} />
                Your Connection Info
              </h3>
              <p className="text-xs text-zinc-600 dark:text-zinc-400 mb-4 leading-relaxed">
                Give these to a friend so they can add you as a trusted source.
              </p>

              <div className="space-y-4">
                <button
                  onClick={copyInvite}
                  disabled={!mySecret}
                  className="w-full py-3 px-4 bg-white dark:bg-zinc-800 border-2 border-indigo-200 dark:border-indigo-900/50 rounded-xl flex items-center justify-between group hover:border-indigo-500 transition-all shadow-sm disabled:opacity-50 disabled:pointer-events-none"
                >
                  <div className="flex items-center gap-3">
                    <div className="w-8 h-8 rounded-lg bg-indigo-100 dark:bg-indigo-900/50 flex items-center justify-center text-indigo-600 dark:text-indigo-400">
                      <Copy size={16} />
                    </div>
                    <div className="text-left">
                      <p className="text-[10px] font-black uppercase tracking-widest text-indigo-600 dark:text-indigo-400">
                        Generate invite msg
                      </p>
                      <p className="text-xs font-bold text-zinc-900 dark:text-zinc-100">
                        Copy ID & Secret
                      </p>
                    </div>
                  </div>
                  {copied === "invite" ? (
                    <div className="flex items-center gap-1 text-green-600 font-bold text-[10px] uppercase">
                      <Check size={14} /> Ready to paste
                    </div>
                  ) : (
                    <ChevronRight
                      size={16}
                      className="text-zinc-300 group-hover:text-indigo-500 group-hover:translate-x-1 transition-all"
                    />
                  )}
                </button>

                <div className="space-y-3 pt-2">
                  <div className="flex flex-col gap-1">
                    <span className="text-[9px] font-black text-zinc-400 uppercase tracking-tighter">
                      Your Profile ID
                    </span>
                    <div className="flex gap-2">
                      <code className="flex-1 bg-white dark:bg-zinc-800 p-2 rounded-lg text-xs font-mono border border-zinc-200 dark:border-zinc-700 truncate">
                        {activeProfile?.id}
                      </code>
                      <button
                        onClick={() => copyToClipboard(activeProfile?.id || "", "id")}
                        className="p-2 bg-indigo-600 text-white rounded-lg hover:bg-indigo-700 transition-colors"
                      >
                        {copied === "id" ? <Check size={14} /> : <Copy size={14} />}
                      </button>
                    </div>
                  </div>

                  <div className="flex flex-col gap-1">
                    <span className="text-[9px] font-black text-zinc-400 uppercase tracking-tighter">
                      Your Shared Secret
                    </span>
                    <div className="flex gap-2">
                      <code className="flex-1 bg-white dark:bg-zinc-800 p-2 rounded-lg text-xs font-mono border border-zinc-200 dark:border-zinc-700 truncate tracking-widest">
                        {mySecret}
                      </code>
                      <button
                        onClick={() => copyToClipboard(mySecret, "secret")}
                        disabled={!mySecret}
                        className="p-2 bg-indigo-600 text-white rounded-lg hover:bg-indigo-700 transition-colors disabled:opacity-50"
                      >
                        {copied === "secret" ? <Check size={14} /> : <Copy size={14} />}
                      </button>
                    </div>
                  </div>
                </div>
              </div>
            </section>

            {/* Friends List */}
            <section>
              <div className="flex justify-between items-center mb-4">
                <h3 className="text-[10px] font-black text-zinc-400 uppercase tracking-widest flex items-center gap-2">
                  <Users size={12} />
                  Your Friends ({contacts.length})
                </h3>
                {!isAdding && !isImporting && (
                  <div className="flex items-center gap-2">
                    <button
                      onClick={() => {
                        setIsImporting(true);
                        setIsAdding(false);
                      }}
                      className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase flex items-center gap-1 hover:bg-indigo-50 dark:hover:bg-indigo-900/30 px-2 py-1 rounded transition-colors"
                    >
                      <ClipboardPaste size={12} />
                      Import
                    </button>
                    <button
                      onClick={() => {
                        setIsAdding(true);
                        setIsImporting(false);
                      }}
                      className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase flex items-center gap-1 hover:bg-indigo-50 dark:hover:bg-indigo-900/30 px-2 py-1 rounded transition-colors"
                    >
                      <UserPlus size={12} />
                      Add Friend
                    </button>
                  </div>
                )}
              </div>

              {isImporting && (
                <motion.form
                  initial={{ opacity: 0, y: -10 }}
                  animate={{ opacity: 1, y: 0 }}
                  onSubmit={
                    previewData
                      ? (e) => {
                          e.preventDefault();
                          handleConfirmPreviewInfo();
                        }
                      : handleImportSubmit
                  }
                  className="bg-indigo-50 dark:bg-indigo-950/20 p-4 rounded-2xl border border-indigo-100 dark:border-indigo-900/50 mb-6 space-y-4"
                >
                  {error && (
                    <div className="bg-red-50 dark:bg-red-950/30 text-red-600 dark:text-red-400 p-3 rounded-xl text-xs font-medium border border-red-200 dark:border-red-900/50 flex items-start gap-2">
                      <Info size={14} className="mt-0.5 shrink-0" />
                      <p>{error}</p>
                    </div>
                  )}

                  <OfflineNote check={importCheck} message={IMPORT_OFFLINE_NOTE} />

                  {!previewData ? (
                    <div className="flex flex-col gap-1">
                      <label
                        htmlFor="contact-import-payload"
                        className="text-[9px] font-black text-indigo-600 dark:text-indigo-400 uppercase tracking-widest"
                      >
                        Paste Bundle
                      </label>
                      <textarea
                        id="contact-import-payload"
                        name="contact-import-payload"
                        autoFocus
                        required
                        placeholder="Paste recommend/invite bundle here..."
                        className="w-full bg-white dark:bg-zinc-900 border border-indigo-100 dark:border-indigo-900/50 rounded-xl px-4 py-3 text-base sm:text-xs font-mono focus:ring-2 focus:ring-indigo-500 outline-none h-24"
                        value={importPayload}
                        onChange={(e) => setImportPayload(e.target.value)}
                      />
                    </div>
                  ) : (
                    <div className="bg-white dark:bg-zinc-900 border border-indigo-100 dark:border-indigo-900/50 rounded-xl p-4 text-center space-y-2">
                      <div className="mx-auto w-10 h-10 bg-indigo-100 dark:bg-indigo-900/50 rounded-full flex items-center justify-center text-indigo-600 dark:text-indigo-400 mb-2">
                        <ClipboardPaste size={20} />
                      </div>
                      <h4 className="text-sm font-bold text-zinc-900 dark:text-white">
                        Import Recommendations
                      </h4>
                      <p className="text-xs text-zinc-500 dark:text-zinc-400">
                        {joinPhrases(importPreviewParts(previewData)) || "0"} recommendation
                        {(previewData.newCount ?? 0) +
                          (previewData.receivedBeforeCount ?? 0) +
                          (previewData.duplicateCount ?? 0) ===
                        1
                          ? ""
                          : "s"}
                        <br />
                        from <span className="font-semibold">{previewData.from}</span>
                      </p>
                      {previewData.shows && previewData.shows.length > 0 && (
                        <div className="pt-2 flex flex-wrap justify-center gap-1">
                          {previewData.shows.slice(0, 5).map((s: any, i: number) => (
                            <div
                              key={i}
                              className="text-[10px] bg-zinc-100 dark:bg-zinc-800 px-2 py-1 rounded flex items-center gap-1 max-w-[140px]"
                            >
                              <MediaTypeBadge mediaType={s.mediaType} />
                              <span className="truncate">{s.title}</span>
                            </div>
                          ))}
                          {previewData.shows.length > 5 && (
                            <div className="text-[10px] bg-zinc-100 dark:bg-zinc-800 px-2 py-1 rounded">
                              +{previewData.shows.length - 5} more
                            </div>
                          )}
                        </div>
                      )}
                    </div>
                  )}

                  <div className="flex gap-2 font-bold">
                    <button
                      type="button"
                      onClick={() => {
                        setIsImporting(false);
                        setImportPayload("");
                        setPreviewData(null);
                        setError(null);
                      }}
                      className="flex-1 py-2 rounded-lg bg-zinc-200 dark:bg-zinc-700 text-zinc-600 dark:text-zinc-300 hover:bg-zinc-300 dark:hover:bg-zinc-600 transition-colors text-xs"
                    >
                      Cancel
                    </button>
                    <button
                      type="submit"
                      disabled={loading || (!importPayload.trim() && !previewData)}
                      className="flex-1 py-2 rounded-lg bg-indigo-600 text-white hover:bg-indigo-700 transition-colors text-xs disabled:opacity-50"
                    >
                      {loading
                        ? previewData
                          ? "Saving..."
                          : "Checking..."
                        : previewData
                          ? "Confirm Import"
                          : "Import"}
                    </button>
                  </div>
                </motion.form>
              )}

              {isAdding && (
                <motion.form
                  ref={formRef}
                  initial={{ opacity: 0, y: -10 }}
                  animate={{ opacity: 1, y: 0 }}
                  onSubmit={handleAdd}
                  className="bg-zinc-50 dark:bg-zinc-800/50 p-4 rounded-2xl border border-zinc-200 dark:border-zinc-700 mb-6 space-y-4"
                >
                  {error && (
                    <div className="bg-red-50 dark:bg-red-950/30 text-red-600 dark:text-red-400 p-3 rounded-xl text-xs font-medium border border-red-200 dark:border-red-900/50 flex items-start gap-2">
                      <Info size={14} className="mt-0.5 shrink-0" />
                      <p>{error}</p>
                    </div>
                  )}
                  <div className="flex flex-col gap-1">
                    <label
                      htmlFor="contact-friend-name"
                      className="text-[9px] font-black text-zinc-500 uppercase"
                    >
                      Friend's Name
                    </label>
                    <input
                      id="contact-friend-name"
                      name="contact-friend-name"
                      ref={inputRef}
                      value={newName}
                      onChange={(e) => setNewName(e.target.value)}
                      placeholder="e.g. Charlie"
                      className="w-full bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 rounded-lg p-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                    />
                    {suggestions.length > 0 && (
                      <div className="flex flex-wrap gap-2 mt-2">
                        {suggestions.map((suggestion) => (
                          <button
                            key={suggestion}
                            type="button"
                            onClick={() => setNewName(suggestion)}
                            className="text-xs px-3 py-1 bg-zinc-200 dark:bg-zinc-700 text-zinc-900 dark:text-zinc-100 rounded-full hover:bg-zinc-300 dark:hover:bg-zinc-600 transition-colors"
                          >
                            {suggestion}
                          </button>
                        ))}
                      </div>
                    )}
                  </div>
                  <div className="flex flex-col gap-1">
                    <label
                      htmlFor="contact-friend-profile-id"
                      className="text-[9px] font-black text-zinc-500 uppercase"
                    >
                      Friend's Profile ID <span className="opacity-60">(Optional)</span>
                    </label>
                    <input
                      id="contact-friend-profile-id"
                      name="contact-friend-profile-id"
                      value={newProfileId}
                      onChange={(e) => setNewProfileId(e.target.value)}
                      placeholder="Paste ID here if they use MyTV"
                      className="w-full bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 rounded-lg p-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none font-mono"
                    />
                  </div>
                  <div className="flex flex-col gap-1">
                    <label
                      htmlFor="contact-friend-secret"
                      className="text-[9px] font-black text-zinc-500 uppercase"
                    >
                      Shared Secret{" "}
                      {!newProfileId.trim() && <span className="opacity-60">(Optional)</span>}
                    </label>
                    <input
                      id="contact-friend-secret"
                      name="contact-friend-secret"
                      value={newSecret}
                      onChange={(e) => setNewSecret(e.target.value)}
                      placeholder="Paste Secret here if they use MyTV"
                      className="w-full bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 rounded-lg p-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none font-mono uppercase tracking-widest"
                    />
                  </div>

                  <div className="flex gap-2 pt-2">
                    <button
                      type="button"
                      onClick={() => {
                        setIsAdding(false);
                        setError(null);
                      }}
                      className="flex-1 py-2 text-xs font-bold text-zinc-500 hover:bg-zinc-200 dark:hover:bg-zinc-700 rounded-xl transition-colors"
                    >
                      Cancel
                    </button>
                    <button
                      disabled={loading}
                      className="flex-1 py-2 text-xs font-bold bg-indigo-600 text-white rounded-xl hover:bg-indigo-700 disabled:opacity-50 transition-colors shadow-lg shadow-indigo-500/20"
                    >
                      {loading ? "Adding..." : "Save Friend"}
                    </button>
                  </div>
                </motion.form>
              )}

              <div className="space-y-2">
                {contacts.length === 0 && !isAdding && (
                  <div className="text-center py-8 bg-zinc-50 dark:bg-zinc-800/30 rounded-2xl border-2 border-dashed border-zinc-100 dark:border-zinc-800">
                    <p className="text-xs text-zinc-400 font-medium italic">
                      No friends added yet.
                    </p>
                  </div>
                )}

                {contacts.map((c) => (
                  <div
                    key={c.id}
                    className="flex items-center justify-between p-3 bg-white dark:bg-zinc-800 rounded-2xl border border-zinc-100 dark:border-zinc-700 gap-2"
                  >
                    {editingId === c.id ? (
                      <>
                        <input
                          autoFocus
                          value={editName}
                          onChange={(e) => setEditName(e.target.value)}
                          onKeyDown={(e) => {
                            if (e.key === "Enter") {
                              e.preventDefault();
                              commitEdit();
                            } else if (e.key === "Escape") {
                              e.preventDefault();
                              cancelEdit();
                            }
                          }}
                          className="flex-1 min-w-0 bg-white dark:bg-zinc-900 border border-indigo-300 dark:border-indigo-700 rounded-lg px-2 py-1.5 text-sm font-bold text-zinc-900 dark:text-zinc-100 focus:ring-2 focus:ring-indigo-500 outline-none"
                          placeholder="Friend's name"
                        />
                        <button
                          onClick={commitEdit}
                          className="p-2 text-indigo-600 hover:bg-indigo-50 dark:hover:bg-indigo-900/30 rounded-lg transition-colors"
                          title="Save"
                        >
                          <Check size={14} />
                        </button>
                        <button
                          onClick={cancelEdit}
                          className="p-2 text-zinc-400 hover:bg-zinc-100 dark:hover:bg-zinc-700 rounded-lg transition-colors"
                          title="Cancel"
                        >
                          <X size={14} />
                        </button>
                      </>
                    ) : (
                      <>
                        <div className="min-w-0 flex-1">
                          <p className="font-bold text-zinc-900 dark:text-zinc-100 text-sm truncate">
                            {c.name}
                          </p>
                          <p className="text-[10px] text-zinc-500 font-mono truncate">
                            {c.friendProfileId}
                          </p>
                        </div>
                        <button
                          onClick={() => beginEdit(c)}
                          className="p-2 text-zinc-300 hover:text-indigo-500 hover:bg-indigo-50 dark:hover:bg-indigo-900/20 rounded-lg transition-colors"
                          title="Rename"
                        >
                          <Edit3 size={14} />
                        </button>
                        <button
                          onClick={() => {
                            if (deletingId === c.id) {
                              handleDelete(c.id);
                              setDeletingId(null);
                            } else {
                              setDeletingId(c.id);
                              setTimeout(() => setDeletingId(null), 3000);
                            }
                          }}
                          className={cn(
                            "flex items-center justify-center rounded-lg transition-all duration-300",
                            deletingId === c.id
                              ? "bg-red-600 text-white min-w-[60px] flex-col py-1"
                              : "p-2 text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/20",
                          )}
                        >
                          <Trash2 size={deletingId === c.id ? 16 : 14} />
                          {deletingId === c.id && (
                            <span className="text-[7px] font-black uppercase mt-0.5">Confirm</span>
                          )}
                        </button>
                      </>
                    )}
                  </div>
                ))}
              </div>
            </section>
          </div>
        </div>
      </motion.div>
      {linkOffer && (
        <LinkToFriendDialog
          friend={linkOffer}
          rows={textRecommendersNamed(recommenders, linkOffer.name)}
          onClose={() => {
            setLinkOffer(null);
            fetchSuggestions();
          }}
        />
      )}
    </div>
  );
};
