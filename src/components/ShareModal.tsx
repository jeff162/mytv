/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import React, { useState, useEffect } from 'react';
import { motion, AnimatePresence } from 'motion/react';
import { X, Send, Check, Copy, Share2, User } from 'lucide-react';
import { api } from '../lib/api';
import { useAuth } from '../lib/AuthContext';
import { cn } from '../lib/utils';

export const ShareModal = ({ isOpen, onClose, initialShowIds = [] }: { 
  isOpen: boolean, 
  onClose: () => void,
  initialShowIds?: string[]
}) => {
  const { activeProfile } = useAuth();
  const [shows, setShows] = useState<any[]>([]);
  const [contacts, setContacts] = useState<any[]>([]);
  const [selectedShows, setSelectedShows] = useState<string[]>(initialShowIds);
  const [selectedContact, setSelectedContact] = useState<string>('');
  const [loading, setLoading] = useState(false);
  const [step, setStep] = useState<'pick' | 'result'>('pick');
  const [payload, setPayload] = useState('');
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    if (isOpen) {
      fetchData();
      setSelectedShows(initialShowIds);
      setStep('pick');
      setPayload('');
    }
  }, [isOpen, initialShowIds]);

  const fetchData = async () => {
    try {
      const [s, c] = await Promise.all([api.getShows(), api.getContacts()]);
      setShows(s);
      setContacts(c);
      if (c.length > 0) setSelectedContact(c[0].id);
    } catch (e) {}
  };

  const toggleShow = (id: string) => {
    setSelectedShows(prev => 
      prev.includes(id) ? prev.filter(x => x !== id) : [...prev, id]
    );
  };

  const handleShare = async () => {
    if (selectedShows.length === 0 || !selectedContact) return;
    setLoading(true);
    try {
      const mySecret = localStorage.getItem(`mytv_secret_${activeProfile?.id}`) || '';
      const { payload } = await api.generateShareBundle(selectedShows, selectedContact, mySecret, activeProfile?.name || 'A Friend');
      setPayload(payload);
      
      const friend = contacts.find(c => c.id === selectedContact);
      const text = `Hey! Here are some TV recommendations for you in MyTV:\n\n${payload}\n\n(Copy this code and click 'Import' in your MyTV app)`;
      
      setStep('result');
    } catch (e) {
      alert("Failed to generate bundle");
    } finally {
      setLoading(false);
    }
  };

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
          document.execCommand('copy');
        } catch (err) {
          console.error('Failed to copy via execCommand', err);
        }

        document.body.removeChild(textArea);
      }
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch (e) {
      console.error('Failed to copy', e);
    }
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
          <header className="flex justify-between items-center mb-6 shrink-0">
            <div>
              <h2 className="text-xl font-black text-zinc-900 dark:text-zinc-100 uppercase tracking-widest leading-none">
                Share Shows
              </h2>
              <p className="text-[10px] text-zinc-500 font-bold uppercase tracking-tighter mt-1">Send your favorites to a friend</p>
            </div>
            <button onClick={onClose} className="p-2 hover:bg-zinc-100 dark:hover:bg-zinc-800 rounded-full transition-colors">
              <X size={20} className="text-zinc-400" />
            </button>
          </header>

          <div className="flex-1 overflow-y-auto min-h-0 pr-1">
            {step === 'pick' ? (
              <div className="space-y-6">
                {/* 1. Pick Friend */}
                <section>
                  <label className="text-[10px] font-black text-zinc-400 uppercase tracking-widest mb-3 flex items-center gap-2">
                    <User size={12} />
                    Choose recipient
                  </label>
                  {contacts.length === 0 ? (
                    <div className="p-4 bg-amber-50 dark:bg-amber-950/20 rounded-2xl border border-amber-100 dark:border-amber-900/50">
                      <p className="text-xs text-amber-700 dark:text-amber-400 font-medium">You need to add a friend in the "Friend Network" first!</p>
                    </div>
                  ) : (
                    <div className="grid grid-cols-2 gap-2">
                      {contacts.map(c => (
                        <button
                          key={c.id}
                          onClick={() => setSelectedContact(c.id)}
                          className={cn(
                            "p-3 rounded-2xl border-2 text-left transition-all",
                            selectedContact === c.id 
                              ? "bg-indigo-50 border-indigo-600 dark:bg-indigo-950/30" 
                              : "bg-zinc-50 border-transparent dark:bg-zinc-800 dark:text-zinc-300"
                          )}
                        >
                          <p className="font-bold text-sm truncate">{c.name}</p>
                          <p className="text-[9px] text-zinc-500 font-mono truncate uppercase">{c.secret}</p>
                        </button>
                      ))}
                    </div>
                  )}
                </section>

                {/* 2. Pick Shows */}
                <section>
                  <div className="flex justify-between items-center mb-3">
                    <label className="text-[10px] font-black text-zinc-400 uppercase tracking-widest flex items-center gap-2">
                      <Share2 size={12} />
                      Select Shows ({selectedShows.length})
                    </label>
                  </div>
                  
                  <div className="space-y-2 max-h-48 overflow-y-auto pr-1">
                    {shows.filter(s => initialShowIds.includes(s.id)).map(s => (
                      <button
                        key={s.id}
                        onClick={() => toggleShow(s.id)}
                        className={cn(
                          "w-full flex items-center gap-3 p-2 rounded-2xl border transition-all text-left group",
                          selectedShows.includes(s.id)
                            ? "bg-indigo-50 border-indigo-200 dark:bg-indigo-950/20 dark:border-indigo-900/50"
                            : "bg-white border-zinc-100 dark:bg-zinc-800/40 dark:border-zinc-700/50"
                        )}
                      >
                        <div className="w-10 h-14 bg-zinc-100 dark:bg-zinc-700 rounded-lg overflow-hidden shrink-0 relative">
                          {s.posterUrl && <img src={s.posterUrl} className="w-full h-full object-cover" referrerPolicy="no-referrer" />}
                          <div className={cn(
                            "absolute inset-0 flex items-center justify-center transition-opacity",
                            selectedShows.includes(s.id) ? "bg-indigo-600/80 opacity-100" : "opacity-0"
                          )}>
                            <Check size={20} className="text-white" strokeWidth={4} />
                          </div>
                        </div>
                        <div className="flex-1 min-w-0">
                          <p className={cn(
                            "font-bold text-sm truncate",
                            selectedShows.includes(s.id) ? "text-indigo-700 dark:text-indigo-300" : "text-zinc-900 dark:text-zinc-100"
                          )}>{s.title}</p>
                          <p className="text-[10px] text-zinc-400 font-black uppercase tracking-widest">{s.service}</p>
                        </div>
                      </button>
                    ))}
                  </div>
                </section>
              </div>
            ) : (
              <div className="flex flex-col items-center justify-center py-4 text-center">
                <div className="flex items-center gap-3 mb-2">
                  <div className="w-8 h-8 bg-green-100 dark:bg-green-950/30 text-green-600 rounded-full flex items-center justify-center shrink-0">
                    <Check size={16} strokeWidth={3} />
                  </div>
                  <h3 className="text-lg font-black text-zinc-900 dark:text-zinc-100 uppercase tracking-widest">Bundle Ready</h3>
                </div>
                <p className="text-xs text-zinc-500 dark:text-zinc-400 mb-6 max-w-xs">
                  Your friend needs this secret code to unlock the recommendations. Copy and send it via your favorite messaging app.
                </p>
                
                <div className="w-full bg-zinc-50 dark:bg-zinc-800 p-4 rounded-2xl border border-zinc-200 dark:border-zinc-700 mb-6">
                  <code className="block text-[10px] text-zinc-400 break-all text-left font-mono line-clamp-3 mb-4">
                    {payload}
                  </code>
                  <button 
                    onClick={copyToClipboard}
                    className="w-full py-3 bg-white dark:bg-zinc-700 rounded-xl border border-zinc-200 dark:border-zinc-600 text-xs font-black uppercase tracking-widest flex items-center justify-center gap-2 hover:bg-zinc-100 transition-colors"
                  >
                    {copied ? <Check size={14} className="text-green-600" /> : <Copy size={14} />}
                    {copied ? 'Copied' : 'Copy Full Message'}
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

          {step === 'pick' && (
            <footer className="pt-6 shrink-0">
              <button
                disabled={selectedShows.length === 0 || !selectedContact || loading}
                onClick={handleShare}
                className="w-full py-4 bg-indigo-600 text-white rounded-2xl font-black uppercase tracking-widest flex items-center justify-center gap-2 disabled:opacity-50 hover:bg-indigo-700 transition-all shadow-xl shadow-indigo-500/30"
              >
                {loading ? 'Preparing...' : (
                  <>
                    <Send size={18} />
                    Share {selectedShows.length} {selectedShows.length === 1 ? 'Show' : 'Shows'}
                  </>
                )}
              </button>
            </footer>
          )}
        </div>
      </motion.div>
    </div>
  );
};
