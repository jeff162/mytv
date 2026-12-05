/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState } from "react";
import { Star, X, MessageSquare, Archive, Share2, Check, Trash2 } from "lucide-react";
import { motion } from "motion/react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import { useRecs } from "../lib/RecsContext";
import type { RecommenderEntry } from "../lib/recommenders";
import RecommendedByField from "./RecommendedByField";
import { cn, isFullyWatched } from "../lib/utils";
import { MAX_RATING, nextRating, ratingLabel } from "../lib/showRating";
import type { ShowStatus, ShowUpdate } from "../lib/types";
import { isMovie } from "../lib/titleIdentity";
import { watchedOnSuggestions } from "../lib/movieAvailability";
import { copyText } from "../lib/clipboard";
import ServicePicker from "./ServicePicker";

interface ArchiveModalProps {
  show: AnnotatedShow;
  onClose: () => void;
  // Retained as an optional callback for components that want to do
  // something after a successful archive (e.g., clear share selection).
  // Library state propagation no longer needs it — that happens via
  // LibraryContext's optimistic updateShow.
  onSuccess?: () => void;
  mode?: "archive" | "review";
}

export default function ArchiveModal({
  show,
  onClose,
  onSuccess,
  mode = "archive",
}: ArchiveModalProps) {
  const { updateShow, deleteShow, sources } = useLibrary();
  const { recommendersFor, saveRecommenders } = useRecs();
  const [recommenders, setRecommenders] = useState<RecommenderEntry[]>(() =>
    recommendersFor("show", show.id).map(({ contactId, name }) => ({ contactId, name })),
  );
  const [rating, setRating] = useState(show.rating || 0);
  const [suggestToOthers, setSuggestToOthers] = useState(!!show.suggestToOthers);
  const [comments, setComments] = useState(show.comments || "");
  const [submitting, setSubmitting] = useState(false);
  const [copied, setCopied] = useState(false);
  const [confirmingDelete, setConfirmingDelete] = useState(false);
  const noun = isMovie(show) ? "movie" : "show";
  // A movie not yet watched is only on Watch Now, whose cards have no
  // delete rail, so its Delete is here (ui-patterns.md → Show card
  // actions). Shows, and watched movies, are deleted from their Library
  // card instead.
  const offersDelete = mode === "review" && isMovie(show) && !show.isArchived;
  // A movie being watched, or already watched, records where it was
  // watched as its service. Until then its availability is worked out from
  // its providers, so a movie not yet watched has no such field.
  const asksWatchedOn = isMovie(show) && (mode === "archive" || !!show.isArchived);
  const [watchedOnOptions] = useState(() => watchedOnSuggestions(show.tmdbData, sources));
  // Watching it starts from the one source it is included on; a review of
  // one watched before this was recorded starts empty rather than guessing.
  const [watchedOn, setWatchedOn] = useState(
    () => show.service || (mode === "archive" ? watchedOnOptions.prefill : null) || "",
  );

  const handleDelete = async () => {
    if (!confirmingDelete) {
      setConfirmingDelete(true);
      setTimeout(() => setConfirmingDelete(false), 3000);
      return;
    }
    onClose();
    await deleteShow(show.id);
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setSubmitting(true);
    try {
      const updateData: ShowUpdate = {
        rating,
        suggestToOthers: suggestToOthers ? 1 : 0,
        comments,
      };
      if (asksWatchedOn && watchedOn !== (show.service ?? "")) {
        updateData.service = watchedOn || null;
      }

      if (mode === "archive") {
        const finalStatus: ShowStatus = isFullyWatched(show) ? "completed" : "archived";
        updateData.isArchived = 1;
        updateData.status = finalStatus;
      }

      await updateShow(show.id, updateData);
      await saveRecommenders("show", show.id, recommenders);
      onSuccess?.();
      onClose();
    } catch (e) {
      console.error(e);
    } finally {
      setSubmitting(false);
    }
  };

  const handleShare = async () => {
    const heading = mode === "archive" || show.isArchived ? "Just finished" : "Reviewing";
    const label = ratingLabel(rating);
    const text = [
      `${isMovie(show) ? "🎬" : "📺"} ${heading}: ${show.title}`,
      ...(label ? [`Rating: ${"⭐".repeat(rating)} ${label}`] : []),
      `"${comments}"`,
      "",
      "Shared via MyTV",
    ].join("\n");
    if (!(await copyText(text))) return;
    setCopied(true);
    setTimeout(() => setCopied(false), 2000);
  };

  return (
    <motion.div
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      className="fixed inset-0 z-[70] flex items-end sm:items-center justify-center p-4 pb-24 sm:pb-4 bg-zinc-900/40 backdrop-blur-sm"
    >
      <motion.div
        initial={{ y: "100%", opacity: 0 }}
        animate={{ y: 0, opacity: 1 }}
        exit={{ y: "100%", opacity: 0 }}
        className="bg-white dark:bg-zinc-900 w-full max-w-sm rounded-3xl p-8 shadow-2xl relative overflow-hidden"
      >
        <button
          onClick={onClose}
          className="absolute top-6 right-6 p-2 text-zinc-400 hover:text-zinc-900 dark:hover:text-zinc-100 transition-colors"
        >
          <X size={20} />
        </button>

        <div className="flex flex-col items-center text-center mb-8">
          <div className="w-20 h-20 bg-indigo-50 dark:bg-indigo-900/30 rounded-3xl flex items-center justify-center mb-4 border border-indigo-100 dark:border-indigo-800">
            {mode === "review" ? (
              <Star className="text-yellow-500 fill-yellow-500" size={32} />
            ) : (
              <Archive className="text-indigo-600 dark:text-indigo-400" size={32} />
            )}
          </div>
          <h2 className="text-2xl font-bold text-zinc-900 dark:text-zinc-100 italic tracking-tight">
            {mode === "archive" ? `Archive "${show.title}"` : "Notes & Review"}
          </h2>
          <p className="text-sm text-zinc-500 mt-1">
            {mode === "archive" ? "Review and move to your collection" : show.title}
          </p>
        </div>

        <form onSubmit={handleSubmit} className="space-y-6">
          {asksWatchedOn && (
            <ServicePicker
              label="Watched on"
              value={watchedOn}
              onChange={setWatchedOn}
              suggestions={{ matches: watchedOnOptions.matches, hint: null }}
            />
          )}

          <div>
            <label
              htmlFor="notes-recommended-by"
              className="text-[10px] font-bold text-zinc-400 uppercase tracking-widest block mb-2 px-1"
            >
              Recommended by
            </label>
            <RecommendedByField
              id="notes-recommended-by"
              value={recommenders}
              onChange={setRecommenders}
              parent={{ kind: "show", id: show.id }}
            />
          </div>

          <div>
            <span className="text-[10px] font-bold text-zinc-400 uppercase tracking-widest block mb-3 px-1">
              Rating
            </span>
            {/* The current rating's star clears it, so a rating added by
                mistake can be taken back. */}
            <div className="flex items-center gap-4 px-2">
              <div className="flex gap-3">
                {Array.from({ length: MAX_RATING }, (_, i) => i + 1).map((star) => (
                  <button
                    key={star}
                    type="button"
                    onClick={() => setRating((current) => nextRating(current, star))}
                    aria-label={`${star} of ${MAX_RATING}: ${ratingLabel(star)}`}
                    aria-pressed={star === rating}
                    className="group relative"
                  >
                    <Star
                      size={32}
                      className={
                        star <= rating
                          ? "fill-yellow-400 text-yellow-400"
                          : "text-zinc-200 dark:text-zinc-700"
                      }
                    />
                    {star <= rating && (
                      <motion.div
                        layoutId="star-glow"
                        className="absolute inset-0 blur-md bg-yellow-400/20 rounded-full -z-10"
                      />
                    )}
                  </button>
                ))}
              </div>
              <span className="text-sm font-bold text-zinc-500 dark:text-zinc-400">
                {ratingLabel(rating) ?? "Not rated"}
              </span>
            </div>
          </div>

          <div className="flex items-center justify-between px-1">
            <div>
              <p className="text-xs font-black uppercase tracking-widest text-zinc-900 dark:text-zinc-100 leading-none">
                Suggest to others
              </p>
              <p className="text-[10px] font-bold text-zinc-400 leading-tight mt-1">
                I&apos;d pass this {noun} on to friends
              </p>
            </div>
            <button
              type="button"
              role="switch"
              aria-checked={suggestToOthers}
              aria-label="Suggest to others"
              onClick={() => setSuggestToOthers((on) => !on)}
              className={cn(
                "w-11 h-6 shrink-0 rounded-full transition-all relative flex items-center px-1 border-2",
                suggestToOthers
                  ? "bg-indigo-600 border-indigo-600"
                  : "bg-zinc-100 dark:bg-zinc-800 border-zinc-200 dark:border-zinc-700",
              )}
            >
              <motion.div
                animate={{ x: suggestToOthers ? 20 : 0 }}
                className="w-3.5 h-3.5 bg-white rounded-full shadow-sm"
              />
            </button>
          </div>

          <div>
            <label
              htmlFor="archive-comments"
              className="text-[10px] font-bold text-zinc-400 uppercase tracking-widest block mb-2 px-1"
            >
              Review / Final Thoughts
            </label>
            <div className="relative">
              <MessageSquare className="absolute left-4 top-4 text-zinc-300" size={18} />
              <textarea
                id="archive-comments"
                name="archive-comments"
                value={comments}
                onChange={(e) => setComments(e.target.value)}
                placeholder={`What did you think of the ${noun}?`}
                rows={4}
                className="w-full pl-12 pr-4 py-3 bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-2xl outline-none focus:border-indigo-500 text-sm font-medium transition-all resize-none"
              />
            </div>
          </div>

          <div className="flex gap-3">
            <button
              type="submit"
              // No rating is required: the dialog is also where notes
              // go on a show not yet finished.
              disabled={submitting}
              className="flex-1 py-4 bg-zinc-900 dark:bg-white text-white dark:text-zinc-900 rounded-2xl font-bold text-lg shadow-xl shadow-zinc-200 dark:shadow-none hover:scale-[1.02] active:scale-95 disabled:opacity-50 transition-all flex items-center justify-center gap-2"
            >
              {mode === "review"
                ? "Save"
                : show.isArchived
                  ? "Update Archive"
                  : isMovie(show)
                    ? "Archive Movie"
                    : "Archive Show"}
            </button>

            {(show.isArchived || mode === "review") && (
              <button
                type="button"
                onClick={handleShare}
                className="w-16 flex items-center justify-center bg-zinc-100 dark:bg-zinc-800 rounded-2xl text-zinc-900 dark:text-zinc-100 hover:bg-zinc-200 transition-colors"
              >
                {copied ? <Check className="text-green-500" size={20} /> : <Share2 size={20} />}
              </button>
            )}
          </div>

          {offersDelete && (
            <button
              type="button"
              onClick={handleDelete}
              className={cn(
                "w-full py-2.5 rounded-2xl text-xs font-bold flex items-center justify-center gap-2 transition-colors",
                confirmingDelete
                  ? "bg-red-600 text-white"
                  : "text-zinc-400 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-500/10",
              )}
            >
              <Trash2 size={14} />
              {confirmingDelete ? "Tap again to delete" : "Delete movie"}
            </button>
          )}
        </form>
      </motion.div>
    </motion.div>
  );
}
