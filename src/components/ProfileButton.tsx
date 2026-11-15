/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useState } from "react";
import { useAuth } from "../lib/AuthContext";
import Portal from "./Portal";
import LocalProfileManager from "./LocalProfileManager";
import ProfileAvatar from "./ProfileAvatar";
import { motion, AnimatePresence } from "motion/react";
import { X, User as UserIcon } from "lucide-react";

export default function ProfileButton() {
  const { activeProfile } = useAuth();
  const [isOpen, setIsOpen] = useState(false);

  return (
    <>
      <button
        onClick={() => setIsOpen(true)}
        aria-label={activeProfile ? `Switch profile (${activeProfile.name})` : "Choose a profile"}
        className={`w-8 h-8 shrink-0 rounded-full overflow-hidden shadow-sm transition-transform bg-zinc-100 dark:bg-zinc-800 flex items-center justify-center text-zinc-400 active:scale-95 cursor-pointer`}
      >
        {activeProfile ? (
          <ProfileAvatar profile={activeProfile} className="w-full h-full text-xs" />
        ) : (
          <UserIcon size={16} />
        )}
      </button>

      <AnimatePresence>
        {isOpen && (
          <Portal>
            <motion.div
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              className="fixed inset-0 z-[60] flex items-center justify-center p-6 bg-zinc-900/60 backdrop-blur-sm"
              onClick={() => setIsOpen(false)}
            >
              <div
                className="bg-zinc-50 dark:bg-zinc-950 w-full max-w-sm rounded-[2rem] p-6 shadow-2xl relative"
                onClick={(e) => e.stopPropagation()}
              >
                <button
                  onClick={() => setIsOpen(false)}
                  className="absolute top-4 right-4 p-2 bg-white dark:bg-zinc-800 rounded-full text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 z-10 shadow-sm"
                >
                  <X size={16} />
                </button>
                <div>
                  <LocalProfileManager onProfileSelect={() => setIsOpen(false)} />
                </div>
              </div>
            </motion.div>
          </Portal>
        )}
      </AnimatePresence>
    </>
  );
}
