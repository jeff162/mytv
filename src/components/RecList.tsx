/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState, useEffect, useRef, useMemo } from "react";
import { useAuth } from "../lib/AuthContext";
import { useLibrary } from "../lib/LibraryContext";
import { useRecs, type PendingRecommendation } from "../lib/RecsContext";
import { useToast } from "../lib/ToastContext";
import { api, ServerUnreachableError } from "../lib/api";
import { IMPORT_NEEDS_SERVER, IMPORT_OFFLINE_NOTE, OfflineNote } from "./NeedsServer";
import { useServerCheck, useServerReachable } from "../lib/useServerReachable";
import {
  Plus,
  MessageSquare,
  Trash2,
  User,
  Download,
  Upload,
  Users,
  Check,
  Star,
  Info,
  ClipboardPaste,
  X,
} from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import { cn, getRecommendationDetails, parseTmdbData, todayCalendarDate } from "../lib/utils";
import { ContactSheet } from "./ContactSheet";
import { ShareModal } from "./ShareModal";
import Portal from "./Portal";
import ProfileButton from "./ProfileButton";
import PageHeader from "./PageHeader";
import { FilterEmptyState, PageFilterButton } from "./PageFilter";
import { filterRecommendations } from "../lib/pageFilter";
import { usePageFilter } from "../lib/usePageFilter";
import { importPreviewParts, joinPhrases, parseImportBundle } from "../lib/bundleUtils";
import {
  getDisplaySourceName,
  getEffectiveActive,
  getSourceByServiceName,
  elsewhereAvailability,
  recommendationServices,
} from "../lib/sourceGraph";
import { movieAvailability } from "../lib/movieAvailability";
import { movieAvailabilityText } from "./MovieWatchList";
import JustWatchCredit from "./JustWatchCredit";
import WhereToWatchModal from "./WhereToWatchModal";
import type { RecommenderEntry } from "../lib/recommenders";
import RecommendedByField from "./RecommendedByField";
import type { Recommendation, Source, TmdbSearchSuggestion } from "../lib/types";
import { isSameTitle, type MediaType } from "../lib/titleIdentity";
import { MediaTypeBadge, MediaTypeChoice } from "./MediaType";
import { unreadableCodeStep } from "../lib/friendSecret";

// A source's name as a card shows it, marked when it is paused.
function sourceLabel(name: string, sources: Source[]): string {
  const source = getSourceByServiceName(sources, name);
  const label = getDisplaySourceName(name, sources);
  return source && !getEffectiveActive(source, sources) ? `${label} · paused` : label;
}

// Where this profile can watch a recommendation, for its card: a movie's
// availability line as Watch Now's Movies view writes it, or the sources a
// show is on, or where else it is when it is on none of them
// (`elsewhereAvailability`). Never the recommendation's own service, which
// is where the recommender watches it (`recommendationServices`). Null
// when nothing is known, such as a title typed in by hand. Flutter's
// `recommendationWatchLine` writes the same.
function watchLine(rec: Recommendation, sources: Source[], today: string): string | null {
  const tmdbData = parseTmdbData(rec.tmdbData);
  if (rec.mediaType === "movie") {
    return tmdbData
      ? movieAvailabilityText(movieAvailability(tmdbData, sources, today).line, today)
      : null;
  }
  const names = recommendationServices(rec, tmdbData, sources);
  if (names.length > 0) {
    return `On ${names.map((name) => sourceLabel(name, sources)).join(", ")}`;
  }
  const elsewhere = elsewhereAvailability(tmdbData);
  switch (elsewhere?.kind) {
    case "streaming": {
      const shown = elsewhere.names.slice(0, ELSEWHERE_NAMES_SHOWN);
      const more = elsewhere.names.length - shown.length;
      return `Not on your sources · streaming on ${shown.join(", ")}${more > 0 ? ` +${more}` : ""}`;
    }
    case "rentOrBuy":
      return "Not on your sources · rent or buy";
    case "notStreaming":
      return "Not streaming";
    default:
      return null;
  }
}

// Services named on a card before "+N"; the rest are in Where to watch.
const ELSEWHERE_NAMES_SHOWN = 2;

// Asks which source a show will be watched on when Accept finds it on more
// than one of the profile's sources. `onDone` gets the pick, or null when
// the dialog is dismissed, which accepts nothing.
function ServiceChoiceModal({
  title,
  options,
  sources,
  onDone,
}: {
  title: string;
  options: string[];
  sources: Source[];
  onDone: (service: string | null) => void;
}) {
  return (
    <motion.div
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      onClick={() => onDone(null)}
      className="fixed inset-0 z-[70] flex items-end sm:items-center justify-center p-4 pb-24 sm:pb-4 bg-zinc-900/40 backdrop-blur-sm"
    >
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        onClick={(e) => e.stopPropagation()}
        role="dialog"
        aria-label={`Where will you watch ${title}?`}
        className="bg-white dark:bg-zinc-900 w-full max-w-sm rounded-3xl p-6 shadow-2xl relative max-h-[85vh] flex flex-col overflow-hidden"
      >
        <button
          onClick={() => onDone(null)}
          aria-label="Close"
          className="absolute top-4 right-4 p-2 text-zinc-400 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors"
        >
          <X size={20} />
        </button>
        <h2 className="text-lg font-bold text-zinc-900 dark:text-zinc-100 italic tracking-tight pr-10">
          Where will you watch it?
        </h2>
        <p className="text-xs text-zinc-500 mb-4 truncate pr-10">{title}</p>
        <div className="flex-1 overflow-y-auto min-h-0 space-y-2">
          {options.map((name) => (
            <button
              key={name}
              onClick={() => onDone(name)}
              className="w-full text-left p-3 rounded-xl border border-zinc-100 dark:border-zinc-800 hover:bg-zinc-50 dark:hover:bg-zinc-800/50 font-bold text-sm text-zinc-900 dark:text-zinc-100 transition-colors"
            >
              {sourceLabel(name, sources)}
            </button>
          ))}
        </div>
      </motion.div>
    </motion.div>
  );
}

function RecCard({
  rec,
  userShows = [],
  today,
  onDelete,
  onAccept,
}: {
  key?: React.Key;
  rec: any;
  userShows?: any[];
  today: string;
  onDelete: (id: string) => void | Promise<void>;
  // Resolves with whether the recommendation was accepted.
  onAccept: (id: string) => Promise<boolean>;
}) {
  const { sources } = useLibrary();
  const { fillRecommendationDetails, recommendersFor } = useRecs();
  const recommendedBy = recommendersFor("recommendation", rec.id)
    .map((row) => row.name)
    .join(", ");
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [isAccepting, setIsAccepting] = useState(false);
  const [showDetails, setShowDetails] = useState(false);
  // Delete in the details asks again before it deletes, like the card's.
  const [confirmingDelete, setConfirmingDelete] = useState(false);

  const existingShow = userShows.find((s) => isSameTitle(s, rec));

  const isArchived = existingShow?.isArchived === 1;
  const duplicateBadge = existingShow
    ? isArchived
      ? "Already Watched"
      : "Already Watching"
    : null;

  // The details are stored with the recommendation and refreshed with the
  // shows; a recommendation that has none yet asks for them once.
  const details = getRecommendationDetails(rec.tmdbData);
  const watchOn = watchLine(rec, sources, today);
  const needsDetails = !!rec.tmdbId && !rec.tmdbData;
  useEffect(() => {
    if (needsDetails) void fillRecommendationDetails(rec.id);
  }, [needsDetails, rec.id, fillRecommendationDetails]);

  // A card with TMDB details opens them, with where the title can be
  // watched; one typed in by hand has nothing more to show.
  const canOpen = !!rec.tmdbData;
  const open = () => {
    if (canOpen) setShowDetails(true);
  };
  const closeDetails = () => {
    setShowDetails(false);
    setConfirmingDelete(false);
  };
  // Accepting from the details leaves them open until the show is
  // accepted, so a dismissed "Where will you watch it?" returns to them.
  const accept = async () => {
    setIsAccepting(true);
    // Accepted, the card leaves the list.
    if (!(await onAccept(rec.id))) setIsAccepting(false);
  };

  return (
    <div
      // The details open in a portal, whose clicks still bubble here
      // through React, so only clicks on the card itself open them.
      onClick={(e) => {
        if (e.currentTarget.contains(e.target as Node)) open();
      }}
      onKeyDown={(e) => {
        if (e.target === e.currentTarget && (e.key === "Enter" || e.key === " ")) {
          e.preventDefault();
          open();
        }
      }}
      role={canOpen ? "button" : undefined}
      tabIndex={canOpen ? 0 : undefined}
      aria-label={canOpen ? `Details for ${rec.title}` : undefined}
      className={cn(
        "relative overflow-hidden group bg-white dark:bg-zinc-900 rounded-2xl border border-zinc-100 dark:border-zinc-800 flex gap-4 p-3",
        canOpen && "cursor-pointer hover:border-indigo-200 dark:hover:border-indigo-800",
      )}
    >
      <div className="w-16 h-24 bg-zinc-100 dark:bg-zinc-800 rounded-lg overflow-hidden shrink-0 flex items-center justify-center">
        {rec.posterUrl ? (
          <img
            src={rec.posterUrl}
            className="w-full h-full object-cover"
            referrerPolicy="no-referrer"
          />
        ) : (
          <MessageSquare className="text-zinc-300" size={24} />
        )}
      </div>

      <div className="flex-1 min-w-0 flex flex-col justify-center">
        <div className="flex justify-between items-start">
          <div className="flex flex-col truncate pr-2">
            <h3 className="font-bold text-zinc-900 dark:text-zinc-100 leading-tight truncate">
              {rec.title}
            </h3>
            {/* TV or Movie, since a series and a film can share a name. */}
            <div className="flex items-center gap-1.5 mt-1">
              <MediaTypeBadge mediaType={rec.mediaType} />
              {duplicateBadge && (
                <span className="inline-block px-1.5 py-0.5 bg-zinc-100 dark:bg-zinc-800 text-zinc-500 text-[9px] font-bold uppercase tracking-widest rounded-md w-fit">
                  {duplicateBadge}
                </span>
              )}
            </div>
          </div>
          <div className="flex gap-1 ml-auto shrink-0">
            {!duplicateBadge && (
              <button
                disabled={isAccepting}
                onClick={(e) => {
                  e.stopPropagation();
                  void accept();
                }}
                className="flex items-center justify-center p-1.5 rounded-lg transition-all text-indigo-400 hover:text-indigo-600 dark:hover:text-indigo-300 bg-indigo-50 dark:bg-indigo-900/30"
                title="Accept & Watch Now"
              >
                <Check size={14} />
              </button>
            )}
            <button
              onClick={(e) => {
                e.stopPropagation();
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
                  : "p-1.5 text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/30",
              )}
            >
              <Trash2 size={deletingId === rec.id ? 16 : 14} />
              {deletingId === rec.id && (
                <span className="text-[7px] font-black uppercase mt-0.5">Confirm</span>
              )}
            </button>
          </div>
        </div>

        <div className="flex items-center gap-1.5 mt-0.5 text-[10px] text-indigo-600 dark:text-indigo-400 font-black uppercase tracking-tighter">
          {watchOn && (
            <>
              <span className="truncate">{watchOn}</span>
              <span className="text-zinc-300 mx-0.5">•</span>
            </>
          )}
          <User size={10} />
          <span className="truncate">{recommendedBy || "Anonymous"}</span>
        </div>

        {details && (
          <div className="flex items-center gap-2 mt-1 text-[10px] font-medium text-zinc-500 dark:text-zinc-400">
            {details.year && <span>{details.year}</span>}
            {details.seasonsCount && (
              <>
                <span className="text-zinc-300">•</span>
                <span>
                  {details.seasonsCount} Season{details.seasonsCount !== 1 ? "s" : ""}
                </span>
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

      <AnimatePresence>
        {showDetails && (
          <Portal>
            <WhereToWatchModal
              heading={rec.title}
              subheading={recommendationDetailsLine(rec)}
              tmdbData={rec.tmdbData}
              sources={sources}
              about={
                <RecommendationAbout rec={rec} recommendedBy={recommendedBy} watchOn={watchOn} />
              }
              actions={
                <>
                  {!duplicateBadge && (
                    <button
                      type="button"
                      disabled={isAccepting}
                      onClick={() => void accept()}
                      className="flex-1 flex items-center justify-center gap-1.5 py-2.5 rounded-xl text-sm font-bold bg-indigo-600 text-white hover:bg-indigo-700 disabled:opacity-50 transition-colors"
                    >
                      <Check size={16} />
                      {isAccepting ? "Accepting…" : "Accept"}
                    </button>
                  )}
                  <button
                    type="button"
                    onClick={() => {
                      if (confirmingDelete) {
                        closeDetails();
                        onDelete(rec.id);
                      } else {
                        setConfirmingDelete(true);
                      }
                    }}
                    className={cn(
                      "flex-1 flex items-center justify-center gap-1.5 py-2.5 rounded-xl text-sm font-bold transition-colors",
                      confirmingDelete
                        ? "bg-red-600 text-white hover:bg-red-700"
                        : "bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-300 hover:text-red-600",
                    )}
                  >
                    <Trash2 size={16} />
                    {confirmingDelete ? "Confirm delete" : "Delete"}
                  </button>
                </>
              }
              onClose={closeDetails}
            />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}

// The details line under a recommendation's title in its Where to watch
// view: year, then seasons for a show or running time for a movie, then
// TMDB's rating.
function recommendationDetailsLine(rec: Recommendation): string | null {
  const data = parseTmdbData(rec.tmdbData);
  const details = getRecommendationDetails(data);
  const runtime = data?.runtime;
  const parts = [
    details?.year,
    rec.mediaType === "movie"
      ? runtime && runtime > 0
        ? `${Math.floor(runtime / 60)}h ${runtime % 60}m`
        : null
      : details?.seasonsCount
        ? `${details.seasonsCount} Season${details.seasonsCount !== 1 ? "s" : ""}`
        : null,
    details?.rating ? `${details.rating}% on TMDB` : null,
  ].filter(Boolean);
  return parts.length > 0 ? parts.join(" · ") : null;
}

// What a recommendation's Where to watch view shows above the providers:
// the card's watch line, the overview, a show's networks, and who
// recommended it with their notes in full.
function RecommendationAbout({
  rec,
  recommendedBy,
  watchOn,
}: {
  rec: Recommendation;
  recommendedBy: string;
  watchOn: string | null;
}) {
  const data = parseTmdbData(rec.tmdbData);
  const networks =
    rec.mediaType === "movie"
      ? []
      : (data?.networks ?? []).map((network) => network.name).filter(Boolean);
  return (
    <div className="space-y-3">
      {watchOn && (
        <p className="text-xs text-indigo-600 dark:text-indigo-400 font-black">{watchOn}</p>
      )}
      {data?.overview && (
        <p className="text-sm text-zinc-700 dark:text-zinc-300 leading-relaxed">{data.overview}</p>
      )}
      {networks.length > 0 && (
        <p className="text-xs text-zinc-500">
          {networks.length === 1 ? "Network" : "Networks"}: {networks.join(", ")}
        </p>
      )}
      <p className="text-xs text-zinc-500 flex items-center gap-1">
        <User size={11} className="shrink-0" />
        <span>Recommended by {recommendedBy || "Anonymous"}</span>
      </p>
      {rec.notes && <p className="text-xs text-zinc-500 italic leading-relaxed">"{rec.notes}"</p>}
    </div>
  );
}

type NewRec = {
  title: string;
  recommenders: RecommenderEntry[];
  notes: string;
  service: string;
  mediaType: MediaType;
  tmdbId: number | null;
  posterUrl: string | null;
};

const EMPTY_NEW_REC: NewRec = {
  title: "",
  recommenders: [],
  notes: "",
  service: "",
  mediaType: "tv",
  tmdbId: null,
  posterUrl: null,
};

// Suggestions carry a thumbnail-sized poster. A saved recommendation keeps
// the size the rest of the app stores (`/api/search`), because its card and
// the show it is accepted into show it at full size. Flutter's form does
// the same.
function fullSizePosterUrl(thumbnailUrl: string | null): string | null {
  return thumbnailUrl?.replace("/w92/", "/w500/") ?? null;
}

// Shows listed for a household send before "+N more".
const PENDING_SHOWS_PREVIEW = 3;

// What accepting a household send did. Flutter's `householdAcceptMessage`
// says the same.
function pendingAcceptMessage(importedCount: number, skippedCount: number): string {
  const accepted = `${importedCount} recommendation${importedCount === 1 ? "" : "s"}`;
  if (skippedCount === 0) return `Accepted ${accepted}!`;
  if (importedCount === 0) return "Nothing new: you already have all of these.";
  return `Accepted ${accepted}. Skipped ${skippedCount} you already have.`;
}

// Why accepting or declining a household send failed. Flutter's
// `householdActionError` says the same.
function pendingActionError(action: "accept" | "decline", error: unknown): string {
  if (error instanceof ServerUnreachableError) {
    return `Can't reach the MyTV server. ${action === "accept" ? "Accept" : "Decline"} again when you're connected.`;
  }
  const reason = error instanceof Error ? error.message : String(error);
  return `Failed to ${action}: ${reason}`;
}

const existingBadge = {
  watching: "Already Watching",
  archived: "Already Watched",
  recommendation: "Already in Recs",
} as const;

// A household send's shows, one row each so a long title cannot crowd the
// others out. Lists the first few with "+N more" to open the rest, unless
// hiding just one would take as much room as showing it.
function PendingShowList({
  shows,
  expanded,
  onExpand,
}: {
  shows: PendingRecommendation["shows"];
  expanded: boolean;
  onExpand: () => void;
}) {
  const shown =
    expanded || shows.length <= PENDING_SHOWS_PREVIEW + 1
      ? shows
      : shows.slice(0, PENDING_SHOWS_PREVIEW);
  return (
    <div className="space-y-1.5 mb-3">
      {shown.map((show, index) => (
        <div
          // A send carries copies of the shows, which have no ids, and the
          // list never reorders.
          key={index}
          className={cn(
            "flex items-center gap-2 bg-zinc-50 dark:bg-zinc-800 rounded-lg px-2 py-1 min-w-0",
            show.existing && "opacity-60",
          )}
        >
          {show.posterUrl ? (
            <img src={show.posterUrl} alt="" className="w-6 h-8 rounded object-cover shrink-0" />
          ) : (
            <div className="w-6 h-8 rounded bg-zinc-200 dark:bg-zinc-700 shrink-0" />
          )}
          <div className="flex-1 min-w-0 text-xs font-medium text-zinc-900 dark:text-zinc-100 truncate">
            {show.title}
          </div>
          <MediaTypeBadge mediaType={show.mediaType} />
          {show.existing && (
            <span className="ml-auto shrink-0 px-1.5 py-0.5 bg-zinc-100 dark:bg-zinc-700 text-zinc-500 text-[9px] font-bold uppercase tracking-widest rounded-md">
              {existingBadge[show.existing]}
            </span>
          )}
        </div>
      ))}
      {shown.length < shows.length && (
        <button
          onClick={onExpand}
          className="w-full text-left bg-zinc-50 dark:bg-zinc-800 hover:bg-zinc-100 dark:hover:bg-zinc-700 rounded-lg px-2 py-1.5 text-xs text-zinc-500"
        >
          +{shows.length - shown.length} more
        </button>
      )}
    </div>
  );
}

export default function RecList() {
  const { activeProfile } = useAuth();
  const { shows, sources } = useLibrary();
  const {
    recs,
    contacts,
    pendingRecommendations,
    loading,
    refetch,
    addRecommendation,
    deleteRecommendation,
    acceptRecommendation,
    recommendersFor,
    saveRecommenders,
    acceptPendingRecommendation,
    declinePendingRecommendation,
  } = useRecs();
  const toast = useToast();
  const pageFilter = usePageFilter("recs");
  const visibleRecs = useMemo(
    () => filterRecommendations(recs, pageFilter.recommenders, pageFilter.filter),
    [recs, pageFilter.recommenders, pageFilter.filter],
  );
  const [isAdding, setIsAdding] = useState(false);
  const [isImporting, setIsImporting] = useState(false);
  // Offline, the household inbox still lists the sends last fetched, but
  // they can only be accepted or declined on the server.
  const serverReachable = useServerReachable();
  // Household sends whose full show list is open.
  const [expandedPendingIds, setExpandedPendingIds] = useState<Set<string>>(() => new Set());
  const [showShareModal, setShowShareModal] = useState(false);
  const [importPayload, setImportPayload] = useState("");
  const [importError, setImportError] = useState<string | null>(null);
  const [importSuccess, setImportSuccess] = useState<string | null>(null);
  const [showContacts, setShowContacts] = useState(false);
  const [contactAddContext, setContactAddContext] = useState<
    { name: string; profileId: string; secret?: string } | undefined
  >(undefined);
  const [newRec, setNewRec] = useState<NewRec>(EMPTY_NEW_REC);
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [suggestions, setSuggestions] = useState<TmdbSearchSuggestion[]>([]);
  // Suggestions come through the server; offline the title is typed in full.
  const [suggestionsOffline, setSuggestionsOffline] = useState(false);
  const importCheck = useServerCheck(isImporting);
  const [showSuggestions, setShowSuggestions] = useState(false);
  const [showManualPaste, setShowManualPaste] = useState(false);
  const disableSuggestions = useRef(false);

  // Clipboard read needs the API plus a secure context. On HTTP-only
  // hostnames (e.g. mytv.local over plain HTTP) it'll be undefined,
  // and we fall back to the textarea automatically.
  const clipboardReadSupported =
    typeof navigator !== "undefined" &&
    !!navigator.clipboard?.readText &&
    (typeof window === "undefined" || window.isSecureContext);

  useEffect(() => {
    const timer = setTimeout(async () => {
      if (disableSuggestions.current) return;
      if (newRec.title.trim().length >= 3 && isAdding) {
        try {
          const data = await api.searchSuggestions(newRec.title);
          setSuggestionsOffline(false);
          setSuggestions(data.results || []);
          setShowSuggestions(true);
        } catch (error) {
          setSuggestions([]);
          if (error instanceof ServerUnreachableError) setSuggestionsOffline(true);
          else console.error("Suggestion fetch failed", error);
        }
      } else {
        setSuggestions([]);
        setShowSuggestions(false);
      }
    }, 400);

    return () => clearTimeout(timer);
  }, [newRec.title, isAdding]);

  // Recs / contacts / pending state and their fetch + force-refresh
  // wiring live in RecsContext now. RecList just reads from useRecs()
  // and calls its mutators.

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeProfile || !newRec.title) return;

    const { recommenders, ...input } = newRec;
    const created = await addRecommendation(input);
    if (!created) {
      toast.error("Failed to add recommendation.");
      return;
    }
    if (recommenders.length > 0) {
      await saveRecommenders("recommendation", created.id, recommenders);
    }
    setNewRec(EMPTY_NEW_REC);
    disableSuggestions.current = false;
    setIsAdding(false);
  };

  const runImport = async (rawPayload: string) => {
    const payload = rawPayload.trim();
    if (!payload) return;
    setImportError(null);
    setImportSuccess(null);
    try {
      const parsedData = parseImportBundle(payload);
      if (!parsedData) {
        setImportError("Invalid format. Paste a valid MyTV bundle.");
        return;
      }

      if (parsedData.type === "mytv-friend-invite") {
        setContactAddContext({
          name: parsedData.name || "",
          profileId: parsedData.profileId || "",
          secret: parsedData.secret || "",
        });
        setImportPayload("");
        setIsImporting(false);
        setShowContacts(true);
        return;
      } else if (parsedData.type === "mytv-backup-shows" || parsedData.type === "mytv-backup-all") {
        setImportError(
          "This is a backup file. To import backups, please go to Settings > Manage Data.",
        );
        return;
      }

      // Assume recommendation bundle
      const payloadToImport = parsedData.v === 1 ? parsedData : payload;

      try {
        const res = await api.importShareBundle(payloadToImport, true);
        if (res.preview) {
          const msgParts = importPreviewParts(res);
          const typeStr =
            msgParts.length === 0
              ? "0 new recommendations"
              : `${joinPhrases(msgParts)} recommendations`;
          const msg = `${typeStr} from ${res.from || "a friend"}.\n\nImport now?`;

          if (window.confirm(msg)) {
            const finalRes = await api.importShareBundle(payloadToImport, false);
            setImportSuccess(
              `Imported ${finalRes.count || 0} show${finalRes.count === 1 ? "" : "s"} from ${finalRes.from || "friend"}!`,
            );
            setImportPayload("");
            setTimeout(() => {
              setIsImporting(false);
              setImportSuccess(null);
            }, 2000);
            await refetch();
          }
        } else {
          setImportError("Failed to analyze bundle.");
        }
      } catch (e: any) {
        if (e.unrecognizedProfileId || e.missingSecret) {
          const step = await unreadableCodeStep({
            name: e.senderName || parsedData.senderName || "Anonymous",
            profileId: e.unrecognizedProfileId || e.friendProfileId || parsedData.senderId || "",
            alreadyFriend: !!e.missingSecret,
          });
          if (step.kind === "addFriend") {
            setContactAddContext(step.draft);
            setShowContacts(true);
          } else if (step.kind === "error") {
            setImportError(step.message);
          }
        } else if (e instanceof ServerUnreachableError) {
          setImportError(IMPORT_NEEDS_SERVER);
        } else {
          setImportError(e.message || "Import failed");
        }
      }
    } catch (e: any) {
      setImportError(e.message || "Import failed");
    }
  };

  const handleImport = async (e: React.FormEvent) => {
    e.preventDefault();
    await runImport(importPayload);
  };

  const handlePasteFromClipboard = async () => {
    setImportError(null);
    try {
      const text = await navigator.clipboard.readText();
      if (!text.trim()) {
        setImportError("Clipboard is empty. Copy a recommendation message and try again.");
        return;
      }
      setImportPayload(text);
      await runImport(text);
    } catch (e: any) {
      // Permission denied / Safari refuses without explicit gesture / browser without API
      setImportError("Couldn't read the clipboard. Use the manual paste box below.");
      setShowManualPaste(true);
    }
  };

  const deleteRec = async (id: string) => {
    try {
      await deleteRecommendation(id);
    } catch (error) {
      console.error(error);
      toast.error("Failed to delete recommendation.");
    }
  };

  const today = todayCalendarDate();
  // The open "Where will you watch it?" dialog, and what to do with its answer.
  const [serviceChoice, setServiceChoice] = useState<{
    title: string;
    options: string[];
    onDone: (service: string | null) => void;
  } | null>(null);

  // The source the accepted show will be watched on: the one source it is
  // on, the user's pick when it is on several, and none when it is on none
  // (or is a movie). Undefined when the user dismisses the pick.
  const chooseService = (rec: Recommendation): Promise<string | null | undefined> => {
    const options = recommendationServices(rec, parseTmdbData(rec.tmdbData), sources);
    if (options.length <= 1) return Promise.resolve(options[0] ?? null);
    return new Promise((resolve) => {
      setServiceChoice({
        title: rec.title,
        options,
        onDone: (service) => {
          setServiceChoice(null);
          resolve(service ?? undefined);
        },
      });
    });
  };

  const handleAccept = async (id: string): Promise<boolean> => {
    // Snapshot the rec so the undo can re-create it if the user changes their mind.
    const snapshot = recs.find((r) => r.id === id);
    if (!snapshot) return false;
    const service = await chooseService(snapshot);
    if (service === undefined) return false;
    const snapshotRecommenders = recommendersFor("recommendation", id).map(
      ({ contactId, name }) => ({ contactId, name }),
    );
    const newShowId = await acceptRecommendation(id, service);
    if (!newShowId) {
      toast.error("Failed to accept recommendation");
      return false;
    }
    toast.undo(`Accepted: ${snapshot.title}`, async () => {
      try {
        await api.deleteShow(newShowId);
        const restored = await addRecommendation({
          title: snapshot.title,
          notes: snapshot.notes,
          service: snapshot.service,
          mediaType: snapshot.mediaType,
          tmdbId: snapshot.tmdbId,
          posterUrl: snapshot.posterUrl,
        });
        if (restored && snapshotRecommenders.length > 0) {
          await saveRecommenders("recommendation", restored.id, snapshotRecommenders);
        }
      } catch (undoErr) {
        console.error("Undo accept failed", undoErr);
        toast.error("Could not undo. Recommendation may need to be re-added manually.");
      }
    });
    return true;
  };

  const handleAcceptPending = async (id: string) => {
    try {
      const result = await acceptPendingRecommendation(id);
      toast.success(pendingAcceptMessage(result.importedCount, result.skippedCount));
    } catch (e) {
      toast.error(pendingActionError("accept", e));
    }
  };

  const handleDeclinePending = async (id: string) => {
    try {
      await declinePendingRecommendation(id);
      toast.success("Declined recommendation");
    } catch (e) {
      toast.error(pendingActionError("decline", e));
    }
  };

  if (loading)
    return <div className="flex justify-center p-12 text-zinc-400">Loading recommendations...</div>;

  return (
    <div className="p-4 pb-24">
      <PageHeader
        title="Recommendations"
        subtitle="What friends are watching"
        rightContent={
          <>
            <PageFilterButton page="recs" state={pageFilter} />
            <button
              onClick={() => setShowContacts(true)}
              className="p-1.5 bg-zinc-100 dark:bg-zinc-800 text-zinc-600 dark:text-zinc-400 rounded-lg hover:bg-zinc-200"
              title="Friend Network"
            >
              <Users size={18} />
            </button>
            <button
              onClick={() => setShowShareModal(true)}
              className="p-1.5 bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 rounded-lg hover:bg-indigo-100"
              title="Share Recommendations"
            >
              <Upload size={18} />
            </button>
            <button
              onClick={() => {
                setIsImporting(true);
                setIsAdding(false);
              }}
              className="p-1.5 bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 rounded-lg hover:bg-indigo-100 relative"
              title="Import Recommendations"
            >
              <Download size={18} />
              {pendingRecommendations.length > 0 && (
                <div className="absolute -top-1 -right-1 w-5 h-5 bg-red-500 text-white text-[10px] rounded-full flex items-center justify-center font-bold">
                  {pendingRecommendations.length}
                </div>
              )}
            </button>
            <button
              onClick={() => {
                if (isAdding) {
                  setNewRec(EMPTY_NEW_REC);
                  disableSuggestions.current = false;
                }
                setIsAdding(!isAdding);
                setIsImporting(false);
              }}
              className={cn(
                "p-1.5 rounded-lg transition-colors shadow-sm",
                isAdding
                  ? "bg-indigo-600 text-white hover:bg-indigo-700"
                  : "bg-indigo-50 dark:bg-indigo-900/30 text-indigo-600 dark:text-indigo-400 hover:bg-indigo-100",
              )}
              title={isAdding ? "Cancel" : "Add Recommendation"}
            >
              {isAdding ? <X size={18} /> : <Plus size={18} />}
            </button>
          </>
        }
      />

      <AnimatePresence>
        {isAdding && (
          <motion.form
            key="add-rec-form"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: "auto", opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            onSubmit={handleAdd}
            className="mb-8 overflow-visible bg-zinc-50 dark:bg-zinc-800/80 rounded-2xl p-4 border border-zinc-200 dark:border-zinc-700 space-y-3"
          >
            <div className="relative z-20">
              <input
                id="rec-title"
                name="rec-title"
                aria-label="Show title"
                required
                placeholder="Show Title"
                className="w-full bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.title}
                onChange={(e) => {
                  disableSuggestions.current = false;
                  setNewRec({ ...newRec, title: e.target.value, tmdbId: null, posterUrl: null });
                }}
                onFocus={() => {
                  if (newRec.title.trim().length >= 3 && !disableSuggestions.current)
                    setShowSuggestions(true);
                }}
                onBlur={() => setTimeout(() => setShowSuggestions(false), 200)}
              />
              {suggestionsOffline && (
                <p className="mt-1 text-[10px] italic text-zinc-500 dark:text-zinc-400">
                  Show suggestions need a connection to MyTV. You can still type the title.
                </p>
              )}
              <AnimatePresence>
                {showSuggestions && suggestions.length > 0 && (
                  <motion.div
                    initial={{ opacity: 0, height: 0 }}
                    animate={{ opacity: 1, height: "auto" }}
                    exit={{ opacity: 0, height: 0 }}
                    className="absolute top-full left-0 right-0 z-[60] mt-2 bg-white dark:bg-zinc-800 rounded-2xl shadow-xl border border-zinc-100 dark:border-zinc-700 overflow-hidden"
                    onMouseDown={(e) => e.preventDefault()}
                  >
                    <div className="max-h-[220px] overflow-y-auto">
                      {suggestions.slice(0, 5).map((s) => (
                        <button
                          key={`${s.mediaType}-${s.tmdbId}`}
                          type="button"
                          onClick={() => {
                            disableSuggestions.current = true;
                            setNewRec({
                              ...newRec,
                              title: s.title,
                              mediaType: s.mediaType,
                              tmdbId: s.tmdbId,
                              posterUrl: fullSizePosterUrl(s.posterUrl),
                            });
                            setShowSuggestions(false);
                          }}
                          className="w-full flex items-center gap-3 p-3 transition-colors text-left hover:bg-zinc-50 dark:hover:bg-zinc-700/50 cursor-pointer border-b border-zinc-50 dark:border-zinc-700 last:border-0"
                        >
                          <div className="w-8 h-12 bg-zinc-100 dark:bg-zinc-700 rounded overflow-hidden flex-shrink-0">
                            {s.posterUrl && (
                              <img
                                src={s.posterUrl}
                                className="w-full h-full object-cover"
                                referrerPolicy="no-referrer"
                              />
                            )}
                          </div>
                          <div className="flex-1 min-w-0">
                            <p className="font-bold text-zinc-900 dark:text-zinc-100 truncate text-sm">
                              {s.title}
                            </p>
                            <div className="flex items-center gap-2">
                              <MediaTypeBadge mediaType={s.mediaType} />
                              {s.year && (
                                <p className="text-[10px] text-zinc-500 font-medium">{s.year}</p>
                              )}
                            </div>
                          </div>
                        </button>
                      ))}
                    </div>
                  </motion.div>
                )}
              </AnimatePresence>
            </div>
            {/* A picked suggestion sets the type; a typed title says it here. */}
            {newRec.tmdbId == null && (
              <MediaTypeChoice
                value={newRec.mediaType}
                onChange={(mediaType) => setNewRec({ ...newRec, mediaType })}
              />
            )}
            <RecommendedByField
              id="rec-recommended-by"
              value={newRec.recommenders}
              onChange={(recommenders) => setNewRec({ ...newRec, recommenders })}
            />
            <div className="flex gap-2">
              <input
                id="rec-service"
                name="rec-service"
                aria-label="Streaming service (optional)"
                placeholder="Service (optional)"
                className="flex-1 bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                value={newRec.service}
                onChange={(e) => setNewRec({ ...newRec, service: e.target.value })}
              />
            </div>
            <textarea
              id="rec-notes"
              name="rec-notes"
              aria-label="Notes"
              placeholder="Notes..."
              className="w-full bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base sm:text-sm focus:ring-2 focus:ring-indigo-500 outline-none h-20 resize-none"
              value={newRec.notes}
              onChange={(e) => setNewRec({ ...newRec, notes: e.target.value })}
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
            key="import-rec-form"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: "auto", opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            onSubmit={handleImport}
            className="mb-8 overflow-hidden bg-indigo-50 dark:bg-indigo-950/20 rounded-2xl p-4 border border-indigo-100 dark:border-indigo-900/50 space-y-3"
          >
            {importError && (
              <div className="bg-red-50 dark:bg-red-950/30 text-red-600 dark:text-red-400 p-3 rounded-xl text-xs font-medium border border-red-200 dark:border-red-900/50 flex items-start gap-2">
                <Info size={14} className="mt-0.5 shrink-0" />
                <p>{importError}</p>
              </div>
            )}

            {importSuccess && (
              <div className="bg-green-50 dark:bg-green-950/30 text-green-600 dark:text-green-400 p-3 rounded-xl text-xs font-medium border border-green-200 dark:border-green-900/50 flex items-start gap-2">
                <Check size={14} className="mt-0.5 shrink-0" />
                <p>{importSuccess}</p>
              </div>
            )}

            <div className="flex justify-between items-center mb-1">
              <h3 className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase tracking-widest">
                Import recommendation
              </h3>
              <button
                type="button"
                onClick={() => {
                  setIsImporting(false);
                  setShowManualPaste(false);
                }}
                className="text-[10px] font-bold text-zinc-400 uppercase"
              >
                Cancel
              </button>
            </div>

            <OfflineNote check={importCheck} message={IMPORT_OFFLINE_NOTE} />

            {clipboardReadSupported && (
              <button
                type="button"
                onClick={handlePasteFromClipboard}
                className="w-full bg-indigo-600 text-white py-3 rounded-xl text-xs font-black uppercase tracking-widest shadow-md hover:bg-indigo-700 transition-colors flex items-center justify-center gap-2"
              >
                <ClipboardPaste size={14} />
                Paste from Clipboard
              </button>
            )}

            {showManualPaste || !clipboardReadSupported ? (
              <>
                <textarea
                  id="rec-import-payload"
                  name="rec-import-payload"
                  aria-label="Recommendation bundle to import"
                  required
                  placeholder="Paste the code your friend sent you here..."
                  className="w-full bg-white dark:bg-zinc-900 border border-indigo-100 dark:border-indigo-900/50 rounded-xl px-4 py-3 text-base sm:text-xs font-mono focus:ring-2 focus:ring-indigo-500 outline-none h-24"
                  value={importPayload}
                  onChange={(e) => setImportPayload(e.target.value)}
                />
                <button
                  type="submit"
                  className="w-full bg-indigo-600 text-white py-3 rounded-xl text-xs font-black uppercase tracking-widest shadow-md hover:bg-indigo-700 transition-colors"
                >
                  Import Now
                </button>
              </>
            ) : (
              <button
                type="button"
                onClick={() => setShowManualPaste(true)}
                className="w-full text-[10px] font-bold text-indigo-500 dark:text-indigo-400 uppercase tracking-widest py-1 hover:text-indigo-700"
              >
                Or paste manually
              </button>
            )}
          </motion.form>
        )}

        {isImporting && pendingRecommendations.length > 0 && (
          <motion.div
            key="pending-recs-panel"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: "auto", opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            className="mb-8 overflow-hidden bg-green-50 dark:bg-green-950/20 rounded-2xl p-4 border border-green-100 dark:border-green-900/50"
          >
            <div className="flex justify-between items-center mb-3">
              <h3 className="text-[10px] font-black text-green-600 dark:text-green-400 uppercase tracking-widest flex items-center gap-2">
                <Users size={12} />
                Local Recommendations ({pendingRecommendations.length})
              </h3>
            </div>

            {!serverReachable && (
              <p className="text-xs italic text-green-700 dark:text-green-400 mb-3">
                You're offline. Accept or decline when you're connected to MyTV.
              </p>
            )}

            <div className="space-y-3 max-h-64 overflow-y-auto">
              {pendingRecommendations.map((pending) => (
                <div
                  key={pending.id}
                  className="bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-800 rounded-xl p-3"
                >
                  <div className="flex items-start justify-between mb-2">
                    <div>
                      <h4 className="font-bold text-zinc-900 dark:text-zinc-100 text-sm">
                        From {pending.senderName}
                      </h4>
                      <p className="text-xs text-zinc-500">
                        {new Date(pending.sentAt).toLocaleDateString()}
                      </p>
                    </div>
                  </div>

                  <PendingShowList
                    shows={pending.shows}
                    expanded={expandedPendingIds.has(pending.id)}
                    onExpand={() => setExpandedPendingIds((prev) => new Set(prev).add(pending.id))}
                  />

                  <div className="flex gap-2">
                    <button
                      onClick={() => handleAcceptPending(pending.id)}
                      disabled={!serverReachable}
                      className="flex-1 bg-green-600 hover:bg-green-700 text-white py-2 px-3 rounded-lg font-bold text-xs transition-colors disabled:opacity-50 disabled:pointer-events-none"
                    >
                      Accept
                    </button>
                    <button
                      onClick={() => handleDeclinePending(pending.id)}
                      disabled={!serverReachable}
                      className="flex-1 bg-zinc-200 dark:bg-zinc-700 hover:bg-zinc-300 dark:hover:bg-zinc-600 text-zinc-700 dark:text-zinc-300 py-2 px-3 rounded-lg font-bold text-xs transition-colors disabled:opacity-50 disabled:pointer-events-none"
                    >
                      Decline
                    </button>
                  </div>
                </div>
              ))}
            </div>
          </motion.div>
        )}
      </AnimatePresence>

      <div className="space-y-4">
        {visibleRecs.length > 0 ? (
          visibleRecs.map((rec) => (
            <RecCard
              key={rec.id}
              rec={rec}
              userShows={shows}
              onDelete={deleteRec}
              today={today}
              onAccept={handleAccept}
            />
          ))
        ) : pageFilter.isOn ? (
          <FilterEmptyState onClear={pageFilter.clear} />
        ) : (
          <div className="text-center py-20 px-6">
            <div className="w-20 h-20 bg-indigo-50 dark:bg-indigo-900/20 rounded-full flex items-center justify-center mx-auto mb-6">
              <Users className="text-indigo-200" size={40} />
            </div>
            <h3 className="text-sm font-black text-zinc-400 uppercase tracking-widest mb-2">
              No recommendations
            </h3>
            <p className="text-xs text-zinc-500 italic max-w-[200px] mx-auto leading-relaxed">
              Connect with friends and swap codes to fill this space!
            </p>
          </div>
        )}
      </div>

      {visibleRecs.some((rec) => rec.tmdbData) && <JustWatchCredit className="text-center mt-4" />}

      <AnimatePresence>
        {serviceChoice && (
          <Portal>
            <ServiceChoiceModal
              title={serviceChoice.title}
              options={serviceChoice.options}
              sources={sources}
              onDone={serviceChoice.onDone}
            />
          </Portal>
        )}
      </AnimatePresence>

      <ContactSheet
        isOpen={showContacts}
        initialAddContext={contactAddContext}
        onClose={() => {
          setShowContacts(false);
          setContactAddContext(undefined);
          // ContactSheet drives all of its add/edit/delete through the
          // RecsContext mutators, so no manual refetch is needed here.
        }}
      />

      <AnimatePresence>
        {showShareModal && (
          <Portal>
            <ShareModal
              isOpen={showShareModal}
              onClose={() => setShowShareModal(false)}
              initialShowIds={[]}
            />
          </Portal>
        )}
      </AnimatePresence>
    </div>
  );
}
