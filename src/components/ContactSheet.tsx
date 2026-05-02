/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import React, { useState, useEffect } from 'react';
import { motion, AnimatePresence } from 'motion/react';
import PageHeader from './PageHeader';
import { X, UserPlus, Trash2, Key, Copy, Check, Users, Info, ChevronRight } from 'lucide-react';
import { api } from '../lib/api';
import { useAuth } from '../lib/AuthContext';
import { cn } from '../lib/utils';

interface Contact {
  id: string;
  name: string;
  profileId: string;
  secret: string;
}

export const ContactSheet = ({ isOpen, onClose }: { isOpen: boolean, onClose: () => void }) => {
  const { activeProfile } = useAuth();
  const [contacts, setContacts] = useState<Contact[]>([]);
  const [loading, setLoading] = useState(false);
  const [copied, setCopied] = useState<string | null>(null);
  const [deletingId, setDeletingId] = useState<string | null>(null);
  
  // Add Friend Form
  const [isAdding, setIsAdding] = useState(false);
  const [newName, setNewName] = useState('');
  const [newProfileId, setNewProfileId] = useState('');
  const [newSecret, setNewSecret] = useState('');
  
  const formRef = React.useRef<HTMLFormElement>(null);
  const inputRef = React.useRef<HTMLInputElement>(null);
  const scrollContainerRef = React.useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (isAdding) {
      // 300ms is the standard animation duration. Wait until it's finished to calculate layout and scroll.
      setTimeout(() => {
        // Focus first, but tell the browser NOT to auto-scroll. 
        // Auto-scrolling only brings the focused input into view, hiding the rest of the form.
        const isIOS = /iPad|iPhone|iPod/.test(navigator.userAgent) && !(window as any).MSStream;
        if (!isIOS) {
          inputRef.current?.focus({ preventScroll: true });
        }
        
        // Now safely scroll the entire container to the bottom so the whole form is visible
        if (scrollContainerRef.current) {
          scrollContainerRef.current.scrollTo({
            top: scrollContainerRef.current.scrollHeight,
            behavior: 'smooth'
          });
        }
      }, 350);
    }
  }, [isAdding]);

  // Your unique secret (deterministic from ID for now, or stored in localstorage if we want to be fancier)
  // For simplicity, we just use a sub-slice of the user ID or a fixed key.
  const mySecret = localStorage.getItem(`mytv_secret_${activeProfile?.id}`) || 
    (() => {
      const s = Math.random().toString(36).substring(2, 10).toUpperCase();
      localStorage.setItem(`mytv_secret_${activeProfile?.id}`, s);
      return s;
    })();

  useEffect(() => {
    if (isOpen) {
      fetchContacts();
    } else {
      setIsAdding(false);
      setNewName('');
      setNewProfileId('');
      setNewSecret('');
    }
  }, [isOpen]);

  const fetchContacts = async () => {
    try {
      const data = await api.getContacts();
      setContacts(data);
    } catch (e) {}
  };

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newName || !newProfileId || !newSecret) return;
    setLoading(true);
    try {
      await api.addContact({ name: newName, profileId: newProfileId, secret: newSecret });
      setNewName('');
      setNewProfileId('');
      setNewSecret('');
      setIsAdding(false);
      fetchContacts();
    } catch (e) {
      alert(e instanceof Error ? e.message : "Failed to add friend");
    } finally {
      setLoading(false);
    }
  };

  const handleDelete = async (id: string) => {
    try {
      await api.deleteContact(id);
      fetchContacts();
    } catch (e) {}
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
          document.execCommand('copy');
        } catch (err) {
          console.error('Failed to copy via execCommand', err);
        }

        document.body.removeChild(textArea);
      }
      setCopied(type);
      setTimeout(() => setCopied(null), 2000);
    } catch (e) {
      console.error('Failed to copy', e);
    }
  };

  const copyInvite = () => {
    const invite = `MyTV Connection Invite:\nProfile ID: ${activeProfile?.id}\nShared Secret: ${mySecret}\n(Add me in your MyTV 'Friend Network' to swap recommendations!)`;
    copyToClipboard(invite, 'invite');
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
            hideProfile
            rightContent={
              <button onClick={onClose} className="p-2 hover:bg-zinc-100 dark:hover:bg-zinc-800 rounded-full transition-colors">
                <X size={20} className="text-zinc-400" />
              </button>
            }
          />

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
                  className="w-full py-3 px-4 bg-white dark:bg-zinc-800 border-2 border-indigo-200 dark:border-indigo-900/50 rounded-xl flex items-center justify-between group hover:border-indigo-500 transition-all shadow-sm"
                >
                  <div className="flex items-center gap-3">
                    <div className="w-8 h-8 rounded-lg bg-indigo-100 dark:bg-indigo-900/50 flex items-center justify-center text-indigo-600 dark:text-indigo-400">
                      <Copy size={16} />
                    </div>
                    <div className="text-left">
                      <p className="text-[10px] font-black uppercase tracking-widest text-indigo-600 dark:text-indigo-400">One-Tap Invite</p>
                      <p className="text-xs font-bold text-zinc-900 dark:text-zinc-100">Copy ID & Secret</p>
                    </div>
                  </div>
                  {copied === 'invite' ? (
                    <div className="flex items-center gap-1 text-green-600 font-bold text-[10px] uppercase">
                      <Check size={14} /> Ready to paste
                    </div>
                  ) : (
                    <ChevronRight size={16} className="text-zinc-300 group-hover:text-indigo-500 group-hover:translate-x-1 transition-all" />
                  )}
                </button>

                <div className="space-y-3 pt-2">
                  <div className="flex flex-col gap-1">
                  <label className="text-[9px] font-black text-zinc-400 uppercase tracking-tighter">Your Profile ID</label>
                  <div className="flex gap-2">
                    <code className="flex-1 bg-white dark:bg-zinc-800 p-2 rounded-lg text-xs font-mono border border-zinc-200 dark:border-zinc-700 truncate">
                      {activeProfile?.id}
                    </code>
                    <button 
                      onClick={() => copyToClipboard(activeProfile?.id || '', 'id')}
                      className="p-2 bg-indigo-600 text-white rounded-lg hover:bg-indigo-700 transition-colors"
                    >
                      {copied === 'id' ? <Check size={14} /> : <Copy size={14} />}
                    </button>
                  </div>
                </div>

                <div className="flex flex-col gap-1">
                  <label className="text-[9px] font-black text-zinc-400 uppercase tracking-tighter">Your Shared Secret</label>
                  <div className="flex gap-2">
                    <code className="flex-1 bg-white dark:bg-zinc-800 p-2 rounded-lg text-xs font-mono border border-zinc-200 dark:border-zinc-700 truncate tracking-widest">
                      {mySecret}
                    </code>
                    <button 
                      onClick={() => copyToClipboard(mySecret, 'secret')}
                      className="p-2 bg-indigo-600 text-white rounded-lg hover:bg-indigo-700 transition-colors"
                    >
                      {copied === 'secret' ? <Check size={14} /> : <Copy size={14} />}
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
                {!isAdding && (
                  <button 
                    onClick={() => setIsAdding(true)}
                    className="text-[10px] font-black text-indigo-600 dark:text-indigo-400 uppercase flex items-center gap-1 hover:bg-indigo-50 dark:hover:bg-indigo-900/30 px-2 py-1 rounded transition-colors"
                  >
                    <UserPlus size={12} />
                    Add Friend
                  </button>
                )}
              </div>

              {isAdding && (
                <motion.form 
                  ref={formRef}
                  initial={{ opacity: 0, y: -10 }}
                  animate={{ opacity: 1, y: 0 }}
                  onSubmit={handleAdd}
                  className="bg-zinc-50 dark:bg-zinc-800/50 p-4 rounded-2xl border border-zinc-200 dark:border-zinc-700 mb-6 space-y-4"
                >
                  <div className="flex flex-col gap-1">
                    <label className="text-[9px] font-black text-zinc-500 uppercase">Friend's Name</label>
                    <input 
                      ref={inputRef}
                      value={newName}
                      onChange={e => setNewName(e.target.value)}
                      placeholder="e.g. Charlie"
                      className="w-full bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 rounded-lg p-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none"
                    />
                  </div>
                  <div className="flex flex-col gap-1">
                    <label className="text-[9px] font-black text-zinc-500 uppercase">Friend's Profile ID</label>
                    <input 
                      value={newProfileId}
                      onChange={e => setNewProfileId(e.target.value)}
                      placeholder="Paste ID here"
                      className="w-full bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 rounded-lg p-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none font-mono"
                    />
                  </div>
                  <div className="flex flex-col gap-1">
                    <label className="text-[9px] font-black text-zinc-500 uppercase">Shared Secret</label>
                    <input 
                      value={newSecret}
                      onChange={e => setNewSecret(e.target.value)}
                      placeholder="Paste Secret here"
                      className="w-full bg-white dark:bg-zinc-800 border border-zinc-200 dark:border-zinc-700 rounded-lg p-2 text-base focus:ring-2 focus:ring-indigo-500 outline-none font-mono uppercase tracking-widest"
                    />
                  </div>
                  
                  <div className="flex gap-2 pt-2">
                    <button 
                      type="button" 
                      onClick={() => setIsAdding(false)}
                      className="flex-1 py-2 text-xs font-bold text-zinc-500 hover:bg-zinc-200 dark:hover:bg-zinc-700 rounded-xl transition-colors"
                    >
                      Cancel
                    </button>
                    <button 
                      disabled={loading}
                      className="flex-1 py-2 text-xs font-bold bg-indigo-600 text-white rounded-xl hover:bg-indigo-700 disabled:opacity-50 transition-colors shadow-lg shadow-indigo-500/20"
                    >
                      {loading ? 'Adding...' : 'Save Friend'}
                    </button>
                  </div>
                </motion.form>
              )}

              <div className="space-y-2">
                {contacts.length === 0 && !isAdding && (
                  <div className="text-center py-8 bg-zinc-50 dark:bg-zinc-800/30 rounded-2xl border-2 border-dashed border-zinc-100 dark:border-zinc-800">
                    <p className="text-xs text-zinc-400 font-medium italic">No friends added yet.</p>
                  </div>
                )}
                
                {contacts.map(c => (
                  <div 
                    key={c.id}
                    className="flex items-center justify-between p-3 bg-white dark:bg-zinc-800 rounded-2xl border border-zinc-100 dark:border-zinc-700"
                  >
                    <div className="min-w-0">
                      <p className="font-bold text-zinc-900 dark:text-zinc-100 text-sm truncate">{c.name}</p>
                      <p className="text-[10px] text-zinc-500 font-mono truncate">{c.profileId}</p>
                    </div>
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
                          : "p-2 text-zinc-300 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/20"
                      )}
                    >
                      <Trash2 size={deletingId === c.id ? 16 : 14} />
                      {deletingId === c.id && <span className="text-[7px] font-black uppercase mt-0.5">Confirm</span>}
                    </button>
                  </div>
                ))}
              </div>
            </section>
          </div>
        </div>
      </motion.div>
    </div>
  );
};
