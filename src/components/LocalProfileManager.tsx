/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useState } from "react";
import { useAuth } from "../lib/AuthContext";
import { useToast } from "../lib/ToastContext";
import { Plus, User, Trash2, Edit3, Check } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import { profileDisplayLabel } from "../lib/profileLabels";

const AVATAR_COLORS = [
  { name: "Pink", hex: "ad1457" },
  { name: "Purple", hex: "6a1b9a" },
  { name: "Indigo", hex: "283593" },
  { name: "Blue", hex: "0277bd" },
  { name: "Teal", hex: "00695c" },
  { name: "Green", hex: "2e7d32" },
  { name: "Orange", hex: "ef6c00" },
  { name: "Slate", hex: "37474f" },
];

// Generates a DiceBear SVG avatar URL using initials. By omitting the 'chars' parameter,
// we rely on DiceBear's default or the specifically passed seed (which we constrain to 2 chars in UI)
const getInitialAvatar = (seed: string, colorHex: string) => {
  return `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(seed)}&backgroundColor=${colorHex}`;
};

export default function LocalProfileManager({
  hideAddProfile,
  onProfileSelect,
}: {
  hideAddProfile?: boolean;
  onProfileSelect?: () => void;
}) {
  const { profiles, switchProfile, createProfile, deleteProfile, updateProfile } = useAuth();
  const toast = useToast();
  const [isAdding, setIsAdding] = useState(profiles.length === 0);
  const [editingProfile, setEditingProfile] = useState<any>(null);
  const [newName, setNewName] = useState("");
  const [newInitials, setNewInitials] = useState("");
  const [newColor, setNewColor] = useState(AVATAR_COLORS[2].hex);
  const [editName, setEditName] = useState("");
  const [editInitials, setEditInitials] = useState("");
  const [editColor, setEditColor] = useState(AVATAR_COLORS[2].hex);

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newName.trim()) return;
    const seed = newInitials.trim() || newName.trim();
    const initialAvatar = getInitialAvatar(seed, newColor);
    await createProfile(newName.trim(), initialAvatar);
    setIsAdding(false);
    setNewName("");
    setNewInitials("");
  };

  const handleUpdate = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingProfile || !editName.trim()) return;

    const seed = editInitials.trim() || editName.trim();
    await updateProfile(editingProfile.id, {
      name: editName.trim(),
      avatar: getInitialAvatar(seed, editColor),
    });

    setEditingProfile(null);
  };

  const handleDeleteProfile = async () => {
    if (!editingProfile) return;
    if (profiles.length <= 1) {
      toast.info("You must have at least one profile.");
      return;
    }
    if (confirm(`Delete profile "${editingProfile.name}" and all their data?`)) {
      await deleteProfile(editingProfile.id);
      setEditingProfile(null);
    }
  };

  const startEditing = (profile: any) => {
    setEditingProfile(profile);
    setEditName(profile.name);
    let currentColor = AVATAR_COLORS[2].hex;
    let currentInitials = "";
    try {
      const decodedAvatar = decodeURIComponent(profile.avatar || "");
      if (decodedAvatar.includes("backgroundColor=")) {
        const match = decodedAvatar.match(/backgroundColor=([a-fA-F0-9]+)/);
        if (match) {
          currentColor = match[1];
        }
      }
      if (decodedAvatar.includes("seed=")) {
        const match = decodedAvatar.match(/seed=([^&]+)/);
        if (match) {
          const seedStr = match[1];
          if (seedStr === profile.name || seedStr.length > 2) {
            // Calculate the initials just like DiceBear does
            currentInitials = seedStr
              .trim()
              .split(/[\s_-]+/)
              .filter(Boolean)
              .map((w: string) => w[0])
              .join("")
              .substring(0, 2)
              .toUpperCase();
          } else {
            currentInitials = seedStr.toUpperCase();
          }
        }
      }
    } catch (e) {}
    setEditColor(currentColor);
    setEditInitials(currentInitials);
  };

  return (
    <div className="w-full max-w-sm">
      <h2 className="text-xl font-bold mb-6 text-zinc-900 dark:text-zinc-100">Select Profile</h2>
      <div className="grid grid-cols-2 gap-4 mb-8">
        {profiles.map((profile) => (
          <motion.div
            key={profile.id}
            whileHover={{ scale: 1.05 }}
            whileTap={{ scale: 0.95 }}
            className="group relative"
          >
            <button
              onClick={() => {
                switchProfile(profile);
                if (onProfileSelect) onProfileSelect();
              }}
              className="w-full aspect-square bg-white dark:bg-zinc-900 border-2 border-zinc-100 dark:border-zinc-800 rounded-3xl p-4 flex flex-col items-center justify-center gap-3 shadow-sm hover:border-indigo-500 transition-all"
            >
              <div className="w-16 h-16 rounded-2xl overflow-hidden bg-zinc-100 dark:bg-zinc-800">
                <img
                  src={profile.avatar ?? undefined}
                  alt={profile.name}
                  className="w-full h-full object-cover"
                />
              </div>
              <span className="font-bold text-sm text-zinc-700 dark:text-zinc-200 truncate w-full text-center">
                {profileDisplayLabel(profile, profiles)}
              </span>
            </button>

            <button
              onClick={(e) => {
                e.stopPropagation();
                startEditing(profile);
              }}
              className="absolute -top-1 -right-1 p-2 bg-white dark:bg-zinc-800 border border-zinc-100 dark:border-zinc-700 rounded-xl text-indigo-500 shadow-lg hover:bg-zinc-50 dark:hover:bg-zinc-700 transition-all active:scale-90"
            >
              <Edit3 size={14} />
            </button>
          </motion.div>
        ))}

        {!hideAddProfile && (
          <button
            onClick={() => setIsAdding(true)}
            className="aspect-square border-2 border-dashed border-zinc-200 dark:border-zinc-800 rounded-3xl flex flex-col items-center justify-center gap-2 text-zinc-400 hover:text-indigo-500 hover:border-indigo-500 transition-all"
          >
            <div className="p-3 bg-zinc-50 dark:bg-zinc-900 rounded-2xl">
              <Plus size={24} />
            </div>
            <span className="font-bold text-xs">Add Profile</span>
          </button>
        )}
      </div>

      <AnimatePresence>
        {(isAdding || editingProfile) && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-[60] flex items-start sm:items-center justify-center p-6 pt-12 sm:pt-6 bg-zinc-900/40 backdrop-blur-sm"
          >
            <div className="bg-white dark:bg-zinc-900 w-full max-w-xs rounded-3xl p-6 shadow-2xl">
              <h3 className="font-bold text-lg mb-4">
                {isAdding ? "New Profile" : "Edit Profile"}
              </h3>
              <form onSubmit={isAdding ? handleAdd : handleUpdate} className="space-y-4">
                <div className="flex gap-2">
                  <div className="flex-1">
                    <label className="block text-[10px] font-black uppercase tracking-widest text-zinc-400 mb-1 ml-1">
                      Name
                    </label>
                    <input
                      autoFocus
                      placeholder="Name"
                      className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl outline-none focus:border-indigo-500 font-bold"
                      value={isAdding ? newName : editName}
                      onChange={(e) =>
                        isAdding ? setNewName(e.target.value) : setEditName(e.target.value)
                      }
                    />
                  </div>
                  <div className="w-24">
                    <label className="block text-[10px] font-black uppercase tracking-widest text-zinc-400 mb-1 ml-1">
                      Initials
                    </label>
                    <input
                      placeholder="Max 2"
                      maxLength={2}
                      title="Custom avatar letters (e.g. JB)"
                      className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl outline-none focus:border-indigo-500 font-bold uppercase text-center placeholder:normal-case"
                      value={isAdding ? newInitials : editInitials}
                      onChange={(e) =>
                        isAdding
                          ? setNewInitials(e.target.value.toUpperCase())
                          : setEditInitials(e.target.value.toUpperCase())
                      }
                    />
                  </div>
                </div>

                <div className="flex flex-wrap justify-center gap-3 py-2">
                  {AVATAR_COLORS.map((color) => {
                    const selected = isAdding ? newColor === color.hex : editColor === color.hex;
                    return (
                      <button
                        key={color.hex}
                        type="button"
                        onClick={() =>
                          isAdding ? setNewColor(color.hex) : setEditColor(color.hex)
                        }
                        className={`w-8 h-8 rounded-full transition-all flex items-center justify-center p-0.5 border-2 ${selected ? "border-indigo-600 scale-110" : "border-transparent"}`}
                        style={{ backgroundColor: `#${color.hex}` }}
                        title={color.name}
                      >
                        {selected && <Check size={14} className="text-white" />}
                      </button>
                    );
                  })}
                </div>

                <div className="flex gap-2 pt-2">
                  <button
                    type="button"
                    onClick={() => {
                      setIsAdding(false);
                      setEditingProfile(null);
                    }}
                    className="flex-1 py-3 text-sm font-bold text-zinc-500"
                  >
                    Cancel
                  </button>
                  <button
                    type="submit"
                    className="flex-1 py-3 bg-indigo-600 text-white rounded-xl font-bold"
                  >
                    {isAdding ? "Create" : "Save"}
                  </button>
                </div>

                {!isAdding && (
                  <button
                    type="button"
                    onClick={handleDeleteProfile}
                    className="w-full py-3 text-xs font-bold text-red-500 flex items-center justify-center gap-2 hover:bg-red-50 dark:hover:bg-red-900/10 rounded-xl transition-colors mt-2"
                  >
                    <Trash2 size={12} /> Delete Profile
                  </button>
                )}
              </form>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
