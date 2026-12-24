/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import React, { useEffect, useState } from "react";
import { useAuth } from "../lib/AuthContext";
import { useToast } from "../lib/ToastContext";
import { Plus, User, Trash2, Edit3, Check } from "lucide-react";
import { motion, AnimatePresence } from "motion/react";
import Dialog from "./Dialog";
import { profileDisplayLabel } from "../lib/profileLabels";
import { DEFAULT_PROFILE_COLOR, normalizeInitials, PROFILE_COLORS } from "../lib/profileAvatar";
import { api } from "../lib/api";
import type { HouseholdRecipient, Profile } from "../lib/types";
import ProfileAvatar from "./ProfileAvatar";
import ProfileOwnerField, { HOUSEHOLD_OWNER, profileOwnerValue } from "./ProfileOwnerField";

export default function LocalProfileManager({
  hideAddProfile,
  onProfileSelect,
}: {
  hideAddProfile?: boolean;
  onProfileSelect?: () => void;
}) {
  const { profiles, switchProfile, createProfile, deleteProfile, updateProfile, setProfileOwner } =
    useAuth();
  const toast = useToast();
  const [isAdding, setIsAdding] = useState(profiles.length === 0);
  const [editingProfile, setEditingProfile] = useState<Profile | null>(null);
  const [newName, setNewName] = useState("");
  const [newInitials, setNewInitials] = useState("");
  const [newColor, setNewColor] = useState<string>(DEFAULT_PROFILE_COLOR);
  const [editName, setEditName] = useState("");
  const [editInitials, setEditInitials] = useState("");
  const [editColor, setEditColor] = useState<string>(DEFAULT_PROFILE_COLOR);
  const [editOwner, setEditOwner] = useState(HOUSEHOLD_OWNER);
  // Private profiles registered from devices. They cannot be picked here,
  // since their data is on their device, but one whose device is gone can
  // be removed.
  const [privateProfiles, setPrivateProfiles] = useState<HouseholdRecipient[]>([]);

  useEffect(() => {
    let current = true;
    api
      .getHouseholdRecipients()
      .then((recipients) => current && setPrivateProfiles(recipients.filter((r) => r.private)))
      // Offline the list is simply not shown.
      .catch(() => current && setPrivateProfiles([]));
    return () => {
      current = false;
    };
  }, []);

  const handleRemovePrivateProfile = async (profile: HouseholdRecipient) => {
    const label = profileDisplayLabel(profile, privateProfiles);
    if (
      !confirm(
        `Remove "${label}"? Sends waiting for it go too. If its device still has it, it comes back the next time that device connects.`,
      )
    ) {
      return;
    }
    try {
      await api.removePrivateProfile(profile.id);
      setPrivateProfiles((prev) => prev.filter((p) => p.id !== profile.id));
    } catch (e) {
      toast.error(`Couldn't remove ${label}: ${e instanceof Error ? e.message : String(e)}`);
    }
  };

  const handleAdd = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newName.trim()) return;
    await createProfile({
      name: newName.trim(),
      initials: normalizeInitials(newInitials) ?? null,
      color: newColor,
    });
    setIsAdding(false);
    setNewName("");
    setNewInitials("");
  };

  const handleUpdate = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingProfile || !editName.trim()) return;

    await updateProfile(editingProfile.id, {
      name: editName.trim(),
      initials: normalizeInitials(editInitials) ?? null,
      color: editColor,
    });
    if (editOwner !== profileOwnerValue(editingProfile)) {
      try {
        await setProfileOwner(editingProfile.id, editOwner === HOUSEHOLD_OWNER ? null : editOwner);
      } catch (e) {
        toast.error(
          `Couldn't change who ${editName.trim()} belongs to: ${e instanceof Error ? e.message : String(e)}`,
        );
        return;
      }
    }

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

  const startEditing = (profile: Profile) => {
    setEditingProfile(profile);
    setEditName(profile.name);
    setEditColor(profile.color || DEFAULT_PROFILE_COLOR);
    setEditInitials(profile.initials ?? "");
    setEditOwner(profileOwnerValue(profile));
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
              <ProfileAvatar profile={profile} className="w-16 h-16 rounded-2xl text-2xl" />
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

      {privateProfiles.length > 0 && (
        <div className="mb-8">
          <h3 className="text-xs font-bold uppercase tracking-widest text-zinc-400 mb-1">
            Device-only profiles
          </h3>
          <p className="text-xs text-zinc-500 dark:text-zinc-400 mb-3">
            Their shows stay on their own device, but the household can send to them.
          </p>
          <div className="space-y-2">
            {privateProfiles.map((profile) => (
              <div
                key={profile.id}
                className="flex items-center gap-3 bg-white dark:bg-zinc-900 border border-zinc-100 dark:border-zinc-800 rounded-2xl p-2 pr-1"
              >
                <ProfileAvatar profile={profile} className="w-8 h-8 rounded-xl text-sm shrink-0" />
                <span className="flex-1 min-w-0 truncate text-sm font-bold text-zinc-700 dark:text-zinc-200">
                  {profileDisplayLabel(profile, privateProfiles)}
                </span>
                <button
                  onClick={() => handleRemovePrivateProfile(profile)}
                  aria-label={`Remove ${profile.name}`}
                  title="Remove"
                  className="p-2 rounded-xl text-zinc-400 hover:text-red-500 hover:bg-red-50 dark:hover:bg-red-950/40 transition-all active:scale-90"
                >
                  <Trash2 size={16} />
                </button>
              </div>
            ))}
          </div>
        </div>
      )}

      <AnimatePresence>
        {(isAdding || editingProfile) && (
          <Dialog width="sm" labelledBy="profile-form-title" bodyClassName="p-6">
            <h3 id="profile-form-title" className="font-bold text-lg mb-4">
              {isAdding ? "New Profile" : "Edit Profile"}
            </h3>
            {/* What the picture will look like, including the name's own
                initials while the Initials box is empty. */}
            <ProfileAvatar
              profile={{
                name: (isAdding ? newName : editName) || " ",
                initials: normalizeInitials(isAdding ? newInitials : editInitials) ?? null,
                color: isAdding ? newColor : editColor,
              }}
              className="w-16 h-16 rounded-2xl text-2xl mx-auto mb-4"
            />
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
                    title="Up to 2 letters for the picture; leave empty to use the name's initials"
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
                {PROFILE_COLORS.map((color) => {
                  const selected = isAdding ? newColor === color.hex : editColor === color.hex;
                  return (
                    <button
                      key={color.hex}
                      type="button"
                      onClick={() => (isAdding ? setNewColor(color.hex) : setEditColor(color.hex))}
                      className={`w-8 h-8 rounded-full transition-all flex items-center justify-center p-0.5 border-2 ${selected ? "border-indigo-600 scale-110" : "border-transparent"}`}
                      style={{ backgroundColor: `#${color.hex}` }}
                      title={color.name}
                    >
                      {selected && <Check size={14} className="text-white" />}
                    </button>
                  );
                })}
              </div>

              {editingProfile && (
                <ProfileOwnerField
                  profile={editingProfile}
                  value={editOwner}
                  onChange={setEditOwner}
                />
              )}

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
          </Dialog>
        )}
      </AnimatePresence>
    </div>
  );
}
