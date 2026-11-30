/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import React, { useState, useEffect, useMemo } from "react";
import { motion, AnimatePresence } from "motion/react";
import { X, Send, Check, Copy, Share2, User, Users, ChevronLeft } from "lucide-react";
import { api, ServerUnreachableError } from "../lib/api";
import NeedsServer from "./NeedsServer";
import { useAuth } from "../lib/AuthContext";
import { useLibrary } from "../lib/LibraryContext";
import { useRecs } from "../lib/RecsContext";
import { useToast } from "../lib/ToastContext";
import { cn } from "../lib/utils";
import { getDisplaySourceName } from "../lib/sourceGraph";
import { profileDisplayLabel } from "../lib/profileLabels";
import { alreadyHasLabel, householdSendMessage } from "../lib/householdShare";
import { countSentToFriend, sentSummary, type SentRecord } from "../lib/sentRecord";
import type { HouseholdRecipient, ShareBundle } from "../lib/types";
import { MediaTypeBadge } from "./MediaType";

export const ShareModal = ({
  isOpen,
  onClose,
  onBack,
  initialShowIds = [],
}: {
  isOpen: boolean;
  onClose: () => void;
  // Given by a page the sheet can return to with the picks kept (Library's
  // share mode, to add more shows). It shows a Back arrow on the first step
  // and receives the shows still picked.
  onBack?: (showIds: string[]) => void;
  initialShowIds?: string[];
}) => {
  const { activeProfile } = useAuth();
  const { shows, sources } = useLibrary();
  const { contacts } = useRecs();
  const toast = useToast();
  const [selectedShows, setSelectedShows] = useState<string[]>(initialShowIds);
  // Household profiles to send to, and friends tagged on a Friends share.
  // Kept apart, so going back and forth between the steps keeps both.
  const [selectedProfiles, setSelectedProfiles] = useState<string[]>([]);
  const [taggedFriends, setTaggedFriends] = useState<string[]>([]);
  const [localProfiles, setLocalProfiles] = useState<HouseholdRecipient[]>([]);
  const [recommendations, setRecommendations] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const [shareMode, setShareMode] = useState<"external" | "local">("external");
  const [step, setStep] = useState<"pick" | "friends" | "result">("pick");
  const [payload, setPayload] = useState("");
  const [bundle, setBundle] = useState<ShareBundle | null>(null);
  const [copied, setCopied] = useState(false);
  // For each show, the picked household recipients who already have it.
  const [alreadyHas, setAlreadyHas] = useState<Record<string, string[]>>({});
  // The profile's sent record, read when the Tag Friends step opens.
  const [sentRecords, setSentRecords] = useState<SentRecord[]>([]);
  // Whether this code's send has been recorded, so copying twice records once.
  const [sendRecorded, setSendRecorded] = useState(false);
  // The "Suggestions only" switch, null until the user flips it: until then it
  // is on whenever it is offered.
  const [suggestionsOnly, setSuggestionsOnly] = useState<boolean | null>(null);

  useEffect(() => {
    if (isOpen) {
      setSelectedShows(initialShowIds);
      setSelectedProfiles([]);
      setTaggedFriends([]);
      setStep("pick");
      setPayload("");
      setBundle(null);
      setAlreadyHas({});
      setSentRecords([]);
      setSendRecorded(false);
      setSuggestionsOnly(null);
      setShareMode("external");
      // Contacts come from RecsContext (already loaded at app boot).
      // Household recipients include private profiles registered from
      // devices, which the profile list leaves out.
      api
        .getHouseholdRecipients()
        .then(setLocalProfiles)
        .catch(() => setLocalProfiles([]));
    }
  }, [isOpen, initialShowIds, activeProfile?.id]);

  const toggleShow = (id: string) => {
    setSelectedShows((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]));
  };

  // Show picker doesn't depend on contact selection anymore — friends
  // are picked in a separate step after the user commits to "Send",
  // and that selection is purely for tracking. If we filtered shows
  // here we'd have to re-sort/re-show them after the user goes
  // through the friends step, which is more confusion than the
  // duplicate-protection it offered is worth.
  const availableShows = useMemo(() => {
    return shows.filter((s) => initialShowIds.length === 0 || initialShowIds.includes(s.id));
  }, [shows, initialShowIds]);

  // "Suggestions only" is offered when the picker lists the whole library and
  // some show is marked "Suggest to others", so the filtered list is never
  // empty. Picked shows stay listed, so the count matches what is shown.
  const offerSuggestionsOnly =
    initialShowIds.length === 0 && availableShows.some((s) => s.suggestToOthers);
  const suggestionsOnlyOn = offerSuggestionsOnly && (suggestionsOnly ?? true);
  const listedShows = suggestionsOnlyOn
    ? availableShows.filter((s) => s.suggestToOthers || selectedShows.includes(s.id))
    : availableShows;

  // Household: mark each listed show a picked recipient already has. The
  // server leaves those out of the send, so the marks say what will happen.
  // Every listed show is checked, not only the picked ones, so the marks
  // are there whichever order the user picks in.
  useEffect(() => {
    if (!isOpen || shareMode !== "local" || selectedProfiles.length === 0) {
      setAlreadyHas({});
      return;
    }
    let current = true;
    api
      .checkHouseholdRecipients(availableShows, selectedProfiles)
      .then(({ recipients }) => {
        if (!current) return;
        const byShow: Record<string, string[]> = {};
        for (const recipient of recipients) {
          for (const showId of recipient.has) {
            (byShow[showId] ??= []).push(recipient.profileId);
          }
        }
        setAlreadyHas(byShow);
      })
      // The marks are a courtesy: the send filters on the server either way.
      .catch(() => current && setAlreadyHas({}));
    return () => {
      current = false;
    };
  }, [isOpen, shareMode, selectedProfiles, availableShows]);

  const profileLabel = (profileId: string) => {
    const profile = localProfiles.find((p) => p.id === profileId);
    if (!profile) return "Someone";
    return profileDisplayLabel(
      profile,
      activeProfile ? [...localProfiles, activeProfile] : localProfiles,
    );
  };

  // Friends: the sent record says which picked shows a tagged friend
  // already got. Without it the step still works, with no summary.
  useEffect(() => {
    if (!isOpen || step !== "friends") return;
    let current = true;
    api
      .getSentRecommendations()
      .then((rows) => current && setSentRecords(rows))
      .catch(() => {});
    return () => {
      current = false;
    };
  }, [isOpen, step]);

  const pickedShows = useMemo(
    () => shows.filter((s) => selectedShows.includes(s.id)),
    [shows, selectedShows],
  );
  // One line per tagged friend who already got some of the picked shows.
  const friendSummaries = contacts
    .filter((contact) => taggedFriends.includes(contact.id) && contact.friendProfileId)
    .map((contact) => {
      const sentCount = countSentToFriend(pickedShows, sentRecords, contact.friendProfileId!);
      return {
        id: contact.id,
        allRepeats: pickedShows.length > 0 && sentCount >= pickedShows.length,
        text: sentSummary(contact.name, sentCount, pickedShows.length),
      };
    })
    .filter((summary) => summary.text !== null);
  const anyAllRepeats = friendSummaries.some((summary) => summary.allRepeats);

  // External flow: pick → (if any contacts in book) friends → result.
  // Tagging friends is optional, so no friends in the book or none tagged
  // both go straight to the code.
  // Local flow stays one-step (must pick at least one local profile).
  const generateExternalBundle = async () => {
    setLoading(true);
    try {
      const { payload, bundle } = await api.generateShareBundle(
        selectedShows,
        activeProfile?.name || "A Friend",
      );
      setPayload(payload);
      setBundle(bundle);
      setSendRecorded(false);
      setStep("result");
    } catch (e: any) {
      toast.error("Failed to share: " + e.message);
    } finally {
      setLoading(false);
    }
  };

  const handleShare = async () => {
    if (selectedShows.length === 0) return;

    if (shareMode === "local") {
      if (selectedProfiles.length === 0) return;
      setLoading(true);
      try {
        const result = await api.sendLocalRecommendations(pickedShows, selectedProfiles);
        const message = householdSendMessage(
          result.sent.map((recipient) => profileLabel(recipient.profileId)),
          result.skipped.map(profileLabel),
        );
        if (result.sent.length === 0) {
          // Nothing went anywhere, so the sheet stays open to pick again.
          toast.info(message);
        } else {
          toast.success(message);
          onClose();
        }
      } catch (e: any) {
        // The sheet stays open with every choice kept, to try again.
        toast.error(
          e instanceof ServerUnreachableError
            ? "Can't reach the MyTV server. Share again when you're connected."
            : "Failed to share: " + e.message,
        );
      } finally {
        setLoading(false);
      }
      return;
    }

    // External
    if (step === "pick" && contacts.length > 0) {
      // Pile-of-pills friend picker, optional.
      setStep("friends");
      return;
    }
    await generateExternalBundle();
  };

  // A Friends send counts once its code is copied: a code can be made and
  // dropped with Back, and one never copied went nowhere. Recorded once
  // per code, for the friends tagged.
  const recordSend = () => {
    if (sendRecorded || taggedFriends.length === 0) return;
    setSendRecorded(true);
    api
      .recordSentShares(selectedShows, taggedFriends)
      .then(({ sent }) => setSentRecords((prev) => [...prev, ...sent]))
      .catch((e: any) => {
        setSendRecorded(false);
        toast.error("Couldn't remember who this was sent to: " + e.message);
      });
  };

  // Back from Bundle Ready goes to the step before it, with every choice
  // kept. The code made is dropped; unless it was copied, it was never
  // sent anywhere.
  const goBack = () => {
    if (step === "result") {
      setPayload("");
      setBundle(null);
      setCopied(false);
      setStep(contacts.length > 0 ? "friends" : "pick");
    } else if (step === "friends") {
      setStep("pick");
    } else {
      onBack?.(selectedShows);
    }
  };

  const toggleIn = (setter: React.Dispatch<React.SetStateAction<string[]>>, id: string) =>
    setter((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]));

  const copyToClipboard = async () => {
    const text = `Hey! Here are some TV recommendations for you in MyTV:\n\n${payload}\n\n(Copy this code and click 'Import' in your MyTV app)`;
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
      } else {
        const textArea = document.createElement("textarea");
        textArea.value = text;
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
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
      recordSend();
    } catch (e) {
      console.error("Failed to copy", e);
    }
  };

  if (!isOpen) return null;

  return (
    <div className="fixed inset-0 z-[100] flex items-end sm:items-center justify-center p-4 bg-black/60 backdrop-blur-sm">
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        className="w-full max-w-lg bg-white dark:bg-zinc-900 rounded-t-3xl sm:rounded-3xl shadow-2xl border border-zinc-200 dark:border-zinc-800 h-[85vh] sm:h-auto max-h-[85vh] flex flex-col overflow-hidden"
      >
        <div className="p-5 flex flex-col min-h-0 overflow-hidden">
          <header className="flex justify-between items-center mb-6 shrink-0">
            <div className="flex items-center gap-3 min-w-0">
              {(step !== "pick" || onBack) && (
                <button
                  onClick={goBack}
                  className="p-1 -ml-1 hover:bg-zinc-100 dark:hover:bg-zinc-800 rounded-full transition-colors text-zinc-400 hover:text-zinc-700 dark:hover:text-zinc-200"
                  title="Back"
                >
                  <ChevronLeft size={20} />
                </button>
              )}
              <div className="min-w-0">
                <h2 className="text-xl font-black text-zinc-900 dark:text-zinc-100 uppercase tracking-widest leading-none">
                  {step === "friends" ? "Tag Friends" : "Share Titles"}
                </h2>
                <p className="text-[10px] text-zinc-500 font-bold uppercase tracking-tighter mt-1">
                  {step === "friends"
                    ? "Optional — to avoid repeats"
                    : "Send your favorites to a friend"}
                </p>
              </div>
            </div>
            <button
              onClick={onClose}
              className="p-2 hover:bg-zinc-100 dark:hover:bg-zinc-800 rounded-full transition-colors"
            >
              <X size={20} className="text-zinc-400" />
            </button>
          </header>

          {step === "pick" && (
            <div className="flex gap-2 mb-6 shrink-0">
              <button
                onClick={() => setShareMode("external")}
                className={cn(
                  "flex-1 py-2 px-4 rounded-xl font-bold text-sm transition-colors",
                  shareMode === "external"
                    ? "bg-indigo-600 text-white"
                    : "bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-400",
                )}
              >
                Friends
              </button>
              <button
                onClick={() => setShareMode("local")}
                className={cn(
                  "flex-1 py-2 px-4 rounded-xl font-bold text-sm transition-colors",
                  shareMode === "local"
                    ? "bg-indigo-600 text-white"
                    : "bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-400",
                )}
              >
                Household
              </button>
            </div>
          )}

          {/* Both kinds of share are made on the server, so offline the chosen
              tab says so instead of offering choices it can't finish. Keyed
              by tab, so picking a tab checks the connection again. */}
          <NeedsServer
            key={shareMode}
            active={step === "pick"}
            action={shareMode === "local" ? "share with household profiles" : "make a share code"}
          >
            {/* Household recipients sit above the show list, so they stay in view
              however many shows are listed. */}
            {step === "pick" && shareMode === "local" && (
              <section className="mb-6 shrink-0">
                <label className="text-[10px] font-black text-zinc-400 uppercase tracking-widest flex items-center gap-2 mb-3">
                  <User size={12} />
                  Send To ({selectedProfiles.length})
                </label>
                {localProfiles.length === 0 ? (
                  <p className="text-xs text-zinc-500 dark:text-zinc-400">
                    No other household profiles are available to share with.
                  </p>
                ) : (
                  <div className="flex flex-wrap gap-2">
                    {localProfiles.map((profile) => {
                      const isSelected = selectedProfiles.includes(profile.id);
                      return (
                        <button
                          key={profile.id}
                          onClick={() => toggleIn(setSelectedProfiles, profile.id)}
                          aria-pressed={isSelected}
                          className={cn(
                            "inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-sm font-bold transition-all active:scale-95",
                            isSelected
                              ? "bg-indigo-600 text-white shadow-sm"
                              : "bg-zinc-100 dark:bg-zinc-800 text-zinc-700 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700",
                          )}
                        >
                          {isSelected ? <Check size={12} /> : <User size={12} />}
                          {profileDisplayLabel(
                            profile,
                            activeProfile ? [...localProfiles, activeProfile] : localProfiles,
                          )}
                        </button>
                      );
                    })}
                  </div>
                )}
              </section>
            )}

            {/* Above the scrolling list, so the count and the Suggestions only switch
              stay in view as the user picks. */}
            {step === "pick" && (
              <div className="flex justify-between items-center mb-3 shrink-0">
                <label className="text-[10px] font-black text-zinc-400 uppercase tracking-widest flex items-center gap-2">
                  <Share2 size={12} />
                  Select Titles ({selectedShows.length})
                </label>
                {offerSuggestionsOnly && (
                  <button
                    type="button"
                    role="switch"
                    aria-checked={suggestionsOnlyOn}
                    onClick={() => setSuggestionsOnly(!suggestionsOnlyOn)}
                    className="flex items-center gap-2 text-[10px] font-black text-zinc-400 uppercase tracking-widest"
                  >
                    Suggestions only
                    <span
                      className={cn(
                        "w-8 h-5 shrink-0 rounded-full transition-all relative flex items-center px-0.5 border-2",
                        suggestionsOnlyOn
                          ? "bg-indigo-600 border-indigo-600"
                          : "bg-zinc-100 dark:bg-zinc-800 border-zinc-200 dark:border-zinc-700",
                      )}
                    >
                      <motion.span
                        animate={{ x: suggestionsOnlyOn ? 12 : 0 }}
                        className="w-3 h-3 bg-white rounded-full shadow-sm"
                      />
                    </span>
                  </button>
                )}
              </div>
            )}

            <div className="flex-1 overflow-y-auto min-h-0 pr-1">
              {step === "pick" ? (
                <div className="space-y-2 min-h-[50vh]">
                  {listedShows.map((s) => (
                    <button
                      key={s.id}
                      onClick={() => toggleShow(s.id)}
                      className={cn(
                        "w-full flex items-center gap-3 p-2 rounded-2xl border transition-all text-left group",
                        selectedShows.includes(s.id)
                          ? "bg-indigo-50 border-indigo-200 dark:bg-indigo-950/20 dark:border-indigo-900/50"
                          : "bg-white border-zinc-100 dark:bg-zinc-800/40 dark:border-zinc-700/50",
                      )}
                    >
                      <div className="w-10 h-14 bg-zinc-100 dark:bg-zinc-700 rounded-lg overflow-hidden shrink-0 relative">
                        {s.posterUrl && (
                          <img
                            src={s.posterUrl}
                            className="w-full h-full object-cover"
                            referrerPolicy="no-referrer"
                          />
                        )}
                        <div
                          className={cn(
                            "absolute inset-0 flex items-center justify-center transition-opacity",
                            selectedShows.includes(s.id)
                              ? "bg-indigo-600/80 opacity-100"
                              : "opacity-0",
                          )}
                        >
                          <Check size={20} className="text-white" strokeWidth={4} />
                        </div>
                      </div>
                      <div className="flex-1 min-w-0">
                        <p
                          className={cn(
                            "font-bold text-sm truncate",
                            selectedShows.includes(s.id)
                              ? "text-indigo-700 dark:text-indigo-300"
                              : "text-zinc-900 dark:text-zinc-100",
                          )}
                        >
                          {s.title}
                        </p>
                        <div className="flex items-center gap-1.5 min-w-0">
                          <MediaTypeBadge mediaType={s.mediaType} />
                          <p className="text-[10px] text-zinc-400 font-black uppercase tracking-widest truncate">
                            {getDisplaySourceName(s.service, sources)}
                          </p>
                        </div>
                        {shareMode === "local" && alreadyHas[s.id]?.length > 0 && (
                          <p className="text-[11px] text-amber-600 dark:text-amber-500 font-bold truncate">
                            {alreadyHasLabel(alreadyHas[s.id].map(profileLabel))}
                          </p>
                        )}
                      </div>
                    </button>
                  ))}
                </div>
              ) : step === "friends" ? (
                <div className="flex flex-col h-full min-h-[40vh]">
                  <div className="mb-4 shrink-0">
                    <label className="text-[10px] font-black text-zinc-400 uppercase tracking-widest flex items-center gap-2 mb-2">
                      <Users size={12} />
                      Tag Friends ({taggedFriends.length}/{contacts.length})
                    </label>
                    <p className="text-xs text-zinc-500 dark:text-zinc-400 leading-relaxed">
                      Tap the friends you're sending this to, and MyTV will remember what each one
                      got and warn you before you send them the same titles again. The code is the
                      same either way.
                    </p>
                  </div>
                  {friendSummaries.length > 0 && (
                    <ul className="mb-4 shrink-0 space-y-1">
                      {friendSummaries.map((summary) => (
                        <li
                          key={summary.id}
                          className={cn(
                            "text-xs font-bold",
                            summary.allRepeats
                              ? "text-amber-600 dark:text-amber-500"
                              : "text-zinc-500 dark:text-zinc-400",
                          )}
                        >
                          {summary.text}
                        </li>
                      ))}
                    </ul>
                  )}
                  <div className="flex flex-wrap gap-2 overflow-y-auto pr-1 flex-1 content-start">
                    {contacts.map((contact) => {
                      const isSelected = taggedFriends.includes(contact.id);
                      return (
                        <button
                          key={contact.id}
                          onClick={() => toggleIn(setTaggedFriends, contact.id)}
                          aria-pressed={isSelected}
                          className={cn(
                            "inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-sm font-bold transition-all active:scale-95",
                            isSelected
                              ? "bg-indigo-600 text-white shadow-sm"
                              : "bg-zinc-100 dark:bg-zinc-800 text-zinc-700 dark:text-zinc-300 hover:bg-zinc-200 dark:hover:bg-zinc-700",
                          )}
                        >
                          {isSelected ? <Check size={12} /> : <User size={12} />}
                          {contact.name}
                        </button>
                      );
                    })}
                  </div>
                </div>
              ) : (
                <div className="flex flex-col items-center justify-center py-4 text-center">
                  <div className="flex items-center gap-3 mb-2">
                    <div className="w-8 h-8 bg-green-100 dark:bg-green-950/30 text-green-600 rounded-full flex items-center justify-center shrink-0">
                      <Check size={16} strokeWidth={3} />
                    </div>
                    <h3 className="text-lg font-black text-zinc-900 dark:text-zinc-100 uppercase tracking-widest">
                      Bundle Ready
                    </h3>
                  </div>
                  <p className="text-xs text-zinc-500 dark:text-zinc-400 mb-6 max-w-xs">
                    Copy the message and send it with your favorite messaging app. Your friend opens
                    it with Import in MyTV.
                  </p>

                  {/* The readable contents of the code, from the bundle the server encrypted,
                    because the code itself means nothing to the person sending it. */}
                  <div className="w-full bg-zinc-50 dark:bg-zinc-800 p-4 rounded-2xl border border-zinc-200 dark:border-zinc-700 mb-6 text-left">
                    {bundle && (
                      <>
                        <p className="text-[10px] font-black text-zinc-400 uppercase tracking-widest flex items-center gap-2 mb-3">
                          <Share2 size={12} />
                          From {bundle.senderName} · {bundle.shows.length}{" "}
                          {bundle.shows.length === 1 ? "Title" : "Titles"}
                        </p>
                        <ul className="space-y-2 mb-4">
                          {bundle.shows.map((show, index) => (
                            <li
                              key={`${show.tmdbId ?? show.title}-${index}`}
                              className="flex items-center gap-3"
                            >
                              <div className="w-10 h-14 bg-zinc-100 dark:bg-zinc-700 rounded-lg overflow-hidden shrink-0">
                                {show.posterUrl && (
                                  <img
                                    src={show.posterUrl}
                                    alt=""
                                    className="w-full h-full object-cover"
                                    referrerPolicy="no-referrer"
                                  />
                                )}
                              </div>
                              <div className="flex-1 min-w-0">
                                <p className="font-bold text-sm truncate text-zinc-900 dark:text-zinc-100">
                                  {show.title}
                                </p>
                                <div className="flex items-center gap-1.5 min-w-0">
                                  <MediaTypeBadge mediaType={show.mediaType ?? "tv"} />
                                  {show.service && (
                                    <p className="text-[10px] text-zinc-400 font-black uppercase tracking-widest truncate">
                                      {show.service}
                                    </p>
                                  )}
                                </div>
                              </div>
                            </li>
                          ))}
                        </ul>
                      </>
                    )}
                    <button
                      onClick={copyToClipboard}
                      className="w-full py-3 bg-white dark:bg-zinc-700 rounded-xl border border-zinc-200 dark:border-zinc-600 text-xs font-black uppercase tracking-widest flex items-center justify-center gap-2 hover:bg-zinc-100 transition-colors"
                    >
                      {copied ? <Check size={14} className="text-green-600" /> : <Copy size={14} />}
                      {copied ? "Copied" : "Copy Full Message"}
                    </button>
                  </div>

                  <button
                    onClick={onClose}
                    className="text-xs font-black text-zinc-400 uppercase tracking-[0.2em] hover:text-zinc-600"
                  >
                    Done
                  </button>
                </div>
              )}
            </div>

            {(step === "pick" || step === "friends") && (
              <footer className="pt-6 shrink-0">
                <button
                  disabled={
                    loading ||
                    selectedShows.length === 0 ||
                    (step === "pick" && shareMode === "local" && selectedProfiles.length === 0)
                  }
                  onClick={handleShare}
                  className="w-full py-4 bg-indigo-600 text-white rounded-2xl font-black uppercase tracking-widest flex items-center justify-center gap-2 disabled:opacity-50 hover:bg-indigo-700 transition-all shadow-xl shadow-indigo-500/30"
                >
                  {loading ? (
                    "Sending..."
                  ) : (
                    <>
                      <Send size={18} />
                      {step === "friends"
                        ? taggedFriends.length > 0
                          ? `${anyAllRepeats ? "Send Anyway" : "Send"} (Tag ${taggedFriends.length})`
                          : "Send Without Tagging"
                        : shareMode === "local"
                          ? `Share Locally (${selectedShows.length} ${selectedShows.length === 1 ? "Title" : "Titles"})`
                          : `Send to Friends (${selectedShows.length} ${selectedShows.length === 1 ? "Title" : "Titles"})`}
                    </>
                  )}
                </button>
              </footer>
            )}
          </NeedsServer>
        </div>
      </motion.div>
    </div>
  );
};
