/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The "Recommended by" field, shared by the Notes dialog, Add Show and Add
// Recommendation: a list of people, each a friend or a name as text.
// Typing lists the friends whose names match and "Use … as text"; an entry
// links to a friend only when the user picks one, because friends can
// share a name. An entry's menu fixes a mistake: a text entry can be
// linked to a friend or added as one, a linked entry kept as text, and any
// entry removed, which never touches the friend. Flutter's
// `RecommendedByField` behaves the same.

import { useMemo, useRef, useState } from "react";
import { Link2, Type, User, UserPlus, X } from "lucide-react";
import { useRecs } from "../lib/RecsContext";
import { useToast } from "../lib/ToastContext";
import { cn } from "../lib/utils";
import type { RecommenderEntry, RecommenderParentKind } from "../lib/recommenders";
import type { Contact } from "../lib/types";
import LinkToFriendDialog, { textRecommendersNamed } from "./LinkToFriendDialog";

const sameEntry = (a: RecommenderEntry, b: RecommenderEntry) =>
  a.contactId || b.contactId
    ? a.contactId === b.contactId
    : a.name.trim().toLowerCase() === b.name.trim().toLowerCase();

export default function RecommendedByField({
  id,
  value,
  onChange,
  onTyping,
  parent,
}: {
  id: string;
  value: RecommenderEntry[];
  onChange: (next: RecommenderEntry[]) => void;
  // Whether a name is typed and not yet an entry, so the host can count it
  // as unsaved.
  onTyping?: (typing: boolean) => void;
  // The show or recommendation being edited, so adding a friend does not
  // offer its own entries again.
  parent?: { kind: RecommenderParentKind; id: string };
}) {
  const { contacts, recommenders, addContact } = useRecs();
  const toast = useToast();
  const [text, setTextValue] = useState("");
  const setText = (next: string) => {
    setTextValue(next);
    onTyping?.(next.trim() !== "");
  };
  const [open, setOpen] = useState(false);
  const [highlight, setHighlight] = useState(0);
  const [menuIndex, setMenuIndex] = useState<number | null>(null);
  const [linking, setLinking] = useState(false);
  const [offer, setOffer] = useState<Contact | null>(null);
  const inputRef = useRef<HTMLInputElement>(null);

  const nameOf = (entry: RecommenderEntry) =>
    (entry.contactId && contacts.find((c) => c.id === entry.contactId)?.name) || entry.name;

  const typed = text.trim();
  const options = useMemo(() => {
    const key = typed.toLowerCase();
    const friends = contacts
      .filter((c) => !value.some((entry) => entry.contactId === c.id))
      .filter((c) => !key || c.name.toLowerCase().includes(key))
      .sort((a, b) => a.name.localeCompare(b.name))
      .map((c): RecommenderEntry => ({ contactId: c.id, name: c.name }));
    const asText: RecommenderEntry[] =
      typed && !value.some((entry) => sameEntry(entry, { contactId: null, name: typed }))
        ? [{ contactId: null, name: typed }]
        : [];
    return [...friends, ...asText];
  }, [contacts, value, typed]);

  const add = (entry: RecommenderEntry) => {
    if (!value.some((existing) => sameEntry(existing, entry))) onChange([...value, entry]);
    setText("");
    setHighlight(0);
    setOpen(false);
  };

  const replace = (index: number, entry: RecommenderEntry | null) => {
    const next = [...value];
    if (entry && !value.some((existing, i) => i !== index && sameEntry(existing, entry))) {
      next[index] = entry;
    } else {
      next.splice(index, 1);
    }
    onChange(next);
    setMenuIndex(null);
    setLinking(false);
  };

  // Adds the entry's name as a friend (a name-only one, which needs no
  // share code), links the entry, and offers the other shows naming them.
  const addAsFriend = async (index: number) => {
    const entry = value[index];
    const friend = await addContact({ name: entry.name.trim() });
    if (!friend) {
      toast.error(`Failed to add ${entry.name.trim()} as a friend.`);
      return;
    }
    replace(index, { contactId: friend.id, name: friend.name });
    if (textRecommendersNamed(recommenders, friend.name, parent).length > 0) setOffer(friend);
  };

  return (
    <div className="space-y-2">
      {value.length > 0 && (
        <ul className="flex flex-wrap gap-2" aria-label="Recommended by">
          {value.map((entry, index) => (
            <li key={`${entry.contactId ?? "text"}:${entry.name}`} className="relative">
              <button
                type="button"
                onClick={() => {
                  setMenuIndex(menuIndex === index ? null : index);
                  setLinking(false);
                }}
                aria-haspopup="menu"
                aria-expanded={menuIndex === index}
                className={cn(
                  "flex items-center gap-1.5 pl-2.5 pr-2 py-1 rounded-full text-xs font-bold border",
                  entry.contactId
                    ? "bg-indigo-50 dark:bg-indigo-900/30 border-indigo-200 dark:border-indigo-800 text-indigo-700 dark:text-indigo-300"
                    : "bg-zinc-50 dark:bg-zinc-800 border-zinc-200 dark:border-zinc-700 text-zinc-700 dark:text-zinc-300",
                )}
              >
                {entry.contactId ? <User size={12} /> : <Type size={12} />}
                {nameOf(entry)}
              </button>
              {menuIndex === index && (
                <div
                  role="menu"
                  className="absolute z-20 mt-1 left-0 min-w-[12rem] bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl shadow-lg p-1"
                >
                  {linking ? (
                    contacts.length === 0 ? (
                      <p className="px-3 py-2 text-xs text-zinc-500">No friends yet.</p>
                    ) : (
                      [...contacts]
                        .sort((a, b) => a.name.localeCompare(b.name))
                        .map((c) => (
                          <MenuItem
                            key={c.id}
                            icon={<User size={14} />}
                            label={c.name}
                            onClick={() => replace(index, { contactId: c.id, name: c.name })}
                          />
                        ))
                    )
                  ) : entry.contactId ? (
                    <MenuItem
                      icon={<Type size={14} />}
                      label="Unlink from friend"
                      onClick={() => replace(index, { contactId: null, name: nameOf(entry) })}
                    />
                  ) : (
                    <>
                      <MenuItem
                        icon={<Link2 size={14} />}
                        label="Link to a friend…"
                        onClick={() => setLinking(true)}
                      />
                      <MenuItem
                        icon={<UserPlus size={14} />}
                        label="Add as friend"
                        onClick={() => void addAsFriend(index)}
                      />
                    </>
                  )}
                  {!linking && (
                    <MenuItem
                      icon={<X size={14} />}
                      label="Remove"
                      onClick={() => replace(index, null)}
                    />
                  )}
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      <div className="relative">
        <input
          ref={inputRef}
          id={id}
          name={id}
          aria-label="Recommended by"
          placeholder={value.length ? "Add someone else" : "Recommended by"}
          autoComplete="off"
          value={text}
          onChange={(e) => {
            setText(e.target.value);
            setHighlight(0);
            setOpen(true);
          }}
          onFocus={() => setOpen(true)}
          // A name typed and left counts as text, as "Use … as text" would.
          onBlur={() => {
            setOpen(false);
            if (typed) add({ contactId: null, name: typed });
          }}
          onKeyDown={(e) => {
            if (e.key === "ArrowDown") {
              e.preventDefault();
              setHighlight((h) => Math.min(h + 1, options.length - 1));
            } else if (e.key === "ArrowUp") {
              e.preventDefault();
              setHighlight((h) => Math.max(h - 1, 0));
            } else if (e.key === "Enter" && open && options[highlight] && typed) {
              e.preventDefault();
              add(options[highlight]);
            } else if (e.key === "Escape") {
              setOpen(false);
            }
          }}
          className="w-full bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl px-4 py-2 text-base sm:text-sm focus:ring-2 focus:ring-indigo-500 outline-none"
        />
        {open && options.length > 0 && (typed || contacts.length > 0) && (
          <ul
            role="listbox"
            className="absolute z-20 mt-1 w-full max-h-56 overflow-y-auto bg-white dark:bg-zinc-900 border border-zinc-200 dark:border-zinc-700 rounded-xl shadow-lg p-1"
          >
            {options.map((option, index) => (
              <li
                key={`${option.contactId ?? "text"}:${option.name}`}
                role="option"
                aria-selected={index === highlight}
                // Before the input's blur, which would add the text.
                onMouseDown={(e) => {
                  e.preventDefault();
                  add(option);
                }}
                className={cn(
                  "flex items-center gap-2 px-3 py-2 rounded-lg text-sm cursor-pointer",
                  index === highlight
                    ? "bg-indigo-50 dark:bg-indigo-900/30"
                    : "hover:bg-zinc-50 dark:hover:bg-zinc-800",
                )}
              >
                {option.contactId ? (
                  <>
                    <User size={14} className="text-indigo-600" />
                    {option.name}
                  </>
                ) : (
                  <>
                    <Type size={14} className="text-zinc-400" />
                    Use &ldquo;{option.name}&rdquo; as text
                  </>
                )}
              </li>
            ))}
          </ul>
        )}
      </div>
      {offer && (
        <LinkToFriendDialog
          friend={offer}
          rows={textRecommendersNamed(recommenders, offer.name, parent)}
          onClose={() => setOffer(null)}
        />
      )}
    </div>
  );
}

function MenuItem({
  icon,
  label,
  onClick,
}: {
  icon: React.ReactNode;
  label: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      role="menuitem"
      onClick={onClick}
      className="w-full flex items-center gap-2 px-3 py-2 rounded-lg text-sm text-zinc-700 dark:text-zinc-200 hover:bg-zinc-50 dark:hover:bg-zinc-800 text-left"
    >
      {icon}
      {label}
    </button>
  );
}
