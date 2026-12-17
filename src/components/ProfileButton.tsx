/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useState } from "react";
import { useAuth } from "../lib/AuthContext";
import Dialog from "./Dialog";
import LocalProfileManager from "./LocalProfileManager";
import ProfileAvatar from "./ProfileAvatar";
import { AnimatePresence } from "motion/react";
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
          <Dialog
            width="sm"
            label="Profiles"
            onDismiss={() => setIsOpen(false)}
            bodyClassName="p-6"
          >
            <button
              onClick={() => setIsOpen(false)}
              aria-label="Close"
              className="absolute top-4 right-4 p-2 bg-white dark:bg-zinc-800 rounded-full text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 z-10 shadow-sm"
            >
              <X size={16} />
            </button>
            <LocalProfileManager onProfileSelect={() => setIsOpen(false)} />
          </Dialog>
        )}
      </AnimatePresence>
    </>
  );
}
