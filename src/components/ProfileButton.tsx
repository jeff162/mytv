/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useState } from 'react';
import { useAuth } from '../lib/AuthContext';
import { firebaseConfig } from '../lib/firebaseConfig';
import Portal from './Portal';
import LocalProfileManager from './LocalProfileManager';
import { motion, AnimatePresence } from 'motion/react';
import { X, LogOut, User as UserIcon } from 'lucide-react';

export default function ProfileButton() {
  const { activeProfile, account, serverConfig, logout } = useAuth();
  const [isOpen, setIsOpen] = useState(false);
  
  if (!activeProfile && !account) return null;

  const isLocalMap = (!firebaseConfig.apiKey || serverConfig?.localDbMode);

  return (
    <>
      <button 
        onClick={() => setIsOpen(true)}
        className={`w-8 h-8 shrink-0 rounded-full overflow-hidden shadow-sm transition-transform bg-zinc-100 dark:bg-zinc-800 flex items-center justify-center text-zinc-400 active:scale-95 cursor-pointer`}
      >
        {activeProfile?.avatar || account?.photoURL ? (
          <img src={activeProfile?.avatar || account?.photoURL || undefined} alt={activeProfile?.name || account?.displayName || ''} className="w-full h-full object-cover" />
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
                onClick={e => e.stopPropagation()}
              >
                <button 
                  onClick={() => setIsOpen(false)}
                  className="absolute top-4 right-4 p-2 bg-white dark:bg-zinc-800 rounded-full text-zinc-500 hover:text-zinc-900 dark:hover:text-zinc-100 z-10 shadow-sm"
                >
                  <X size={16} />
                </button>
                <div>
                  <LocalProfileManager onProfileSelect={() => setIsOpen(false)} />
                  {account && account.uid !== 'local' && (
                    <div className="pt-6 mt-6 border-t border-zinc-200 dark:border-zinc-800">
                      <p className="text-xs text-center text-zinc-500 mb-4 font-medium uppercase tracking-wider">Signed in as {account.email}</p>
                      <button 
                        onClick={() => {
                          logout();
                          setIsOpen(false);
                        }} 
                        className="w-full flex items-center justify-center gap-2 py-3 rounded-xl bg-zinc-100 text-zinc-600 dark:bg-zinc-800 dark:text-zinc-400 font-bold hover:bg-zinc-200 dark:hover:bg-zinc-700 transition-colors"
                      >
                        <LogOut size={16} />
                        Sign Out
                      </button>
                    </div>
                  )}
                </div>
              </div>
            </motion.div>
          </Portal>
        )}
      </AnimatePresence>
    </>
  );
}
