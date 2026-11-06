/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState } from "react";
import { Star, X, MessageSquare, Archive, Share2, Check } from "lucide-react";
import { motion } from "motion/react";
import { useLibrary, type AnnotatedShow } from "../lib/LibraryContext";
import { parseTmdbData } from "../lib/utils";
import type { ShowStatus, ShowUpdate } from "../lib/types";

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
  const { updateShow } = useLibrary();
  const [rating, setRating] = useState(show.rating || 0);
  const [comments, setComments] = useState(show.comments || "");
  const [submitting, setSubmitting] = useState(false);
  const [copied, setCopied] = useState(false);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setSubmitting(true);
    try {
      const updateData: ShowUpdate = {
        rating,
        comments,
      };

      if (mode === "archive") {
        // Determine if really completed
        let finalStatus: ShowStatus = "archived";
        if (show.totalSeasons && show.currentSeason >= show.totalSeasons) {
          const tmdbData = parseTmdbData(show.tmdbData);
          if (tmdbData?.seasons) {
            const lastSeason = tmdbData.seasons.find((s) => s.season_number === show.totalSeasons);
            if (lastSeason && show.currentEpisode >= (lastSeason.episode_count ?? 0)) {
              finalStatus = "completed";
            }
          } else {
            finalStatus = "completed";
          }
        }
        updateData.isArchived = 1;
        updateData.status = finalStatus;
      }

      await updateShow(show.id, updateData);
      onSuccess?.();
      onClose();
    } catch (e) {
      console.error(e);
    } finally {
      setSubmitting(false);
    }
  };

  const handleShare = () => {
    const stars = "⭐".repeat(rating);
    const text =
      mode === "archive" || show.isArchived
        ? `📺 Just finished: ${show.title}\nRating: ${stars}\n"${comments}"\n\nShared via MyTV`
        : `📺 Reviewing: ${show.title}\nRating: ${stars}\n"${comments}"\n\nShared via MyTV`;
    navigator.clipboard.writeText(text);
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
            {mode === "archive" ? "Archive" : "Review"} "{show.title}"
          </h2>
          <p className="text-sm text-zinc-500 mt-1">
            {mode === "archive"
              ? "Review and move to your collection"
              : "Share your thoughts on this show"}
          </p>
        </div>

        <form onSubmit={handleSubmit} className="space-y-6">
          <div>
            <span className="text-[10px] font-bold text-zinc-400 uppercase tracking-widest block mb-3 px-1">
              Final Rating
            </span>
            <div className="flex justify-between px-2">
              {[1, 2, 3, 4, 5].map((star) => (
                <button
                  key={star}
                  type="button"
                  onClick={() => setRating(star)}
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
                placeholder="What did you think of the show?"
                rows={4}
                className="w-full pl-12 pr-4 py-3 bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-2xl outline-none focus:border-indigo-500 text-sm font-medium transition-all resize-none"
              />
            </div>
          </div>

          <div className="flex gap-3">
            <button
              type="submit"
              // Rating is required for explicit "Review" mode (the
              // user opened this specifically to enter one) but
              // optional for Archive mode — the goal there is moving
              // the show off the active list, and forcing a rating
              // turned that into a chore. Users can add a review
              // later from the archived-tab Review button.
              disabled={submitting || (mode === "review" && rating === 0)}
              className="flex-1 py-4 bg-zinc-900 dark:bg-white text-white dark:text-zinc-900 rounded-2xl font-bold text-lg shadow-xl shadow-zinc-200 dark:shadow-none hover:scale-[1.02] active:scale-95 disabled:opacity-50 transition-all flex items-center justify-center gap-2"
            >
              {mode === "review"
                ? "Save Review"
                : show.isArchived
                  ? "Update Archive"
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
        </form>
      </motion.div>
    </motion.div>
  );
}
