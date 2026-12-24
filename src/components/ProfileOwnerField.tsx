/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { useEffect, useState } from "react";
import { api } from "../lib/api";
import { useServerCheck } from "../lib/useServerReachable";
import type { Profile, ProfileDevice } from "../lib/types";
import { OfflineNote } from "./NeedsServer";

// The household, rather than a device, as the select's value.
export const HOUSEHOLD_OWNER = "";

/** The owner [profile] has now, as the select's value. */
export function profileOwnerValue(profile: Profile): string {
  return profile.ownerKind === "device" && profile.ownerDeviceId
    ? profile.ownerDeviceId
    : HOUSEHOLD_OWNER;
}

// Who the profile belongs to (server/services/profileOwner.ts), which the
// editor saves with the rest. The devices offered are those that have synced
// the profile recently, as only one holding a copy can be given it. One with
// no name can't be told apart (an app from before devices sent their name), so
// it is left out unless the profile already belongs to it. Changing the owner
// needs the server, so offline the choice stays as it is.
export default function ProfileOwnerField({
  profile,
  value,
  onChange,
}: {
  profile: Profile;
  value: string;
  onChange: (value: string) => void;
}) {
  const check = useServerCheck();
  const [devices, setDevices] = useState<ProfileDevice[] | null>(null);

  useEffect(() => {
    if (!check.reachable) return;
    let current = true;
    api
      .getProfileDevices(profile.id)
      .then(
        (list) =>
          current &&
          setDevices(list.filter((d) => d.name?.trim() || d.deviceId === profile.ownerDeviceId)),
      )
      .catch(() => current && setDevices(null));
    return () => {
      current = false;
    };
  }, [profile.id, profile.ownerDeviceId, check.reachable]);

  const named = (device: ProfileDevice) => device.name?.trim() || "Unnamed device";
  const nameCounts = new Map<string, number>();
  for (const device of devices ?? []) {
    nameCounts.set(named(device), (nameCounts.get(named(device)) ?? 0) + 1);
  }
  // Two devices with one name are told apart by when each last synced.
  const label = (device: ProfileDevice) =>
    (nameCounts.get(named(device)) ?? 0) > 1
      ? `${named(device)} (synced ${new Date(device.lastSeenAt).toLocaleDateString()})`
      : named(device);
  const current = profileOwnerValue(profile);
  const currentListed =
    current === HOUSEHOLD_OWNER || (devices ?? []).some((d) => d.deviceId === current);

  return (
    <div>
      <label
        htmlFor="profile-owner"
        className="block text-[10px] font-black uppercase tracking-widest text-zinc-400 mb-1 ml-1"
      >
        Belongs to
      </label>
      <select
        id="profile-owner"
        value={value}
        disabled={!check.reachable || devices === null}
        onChange={(e) => onChange(e.target.value)}
        className="w-full px-4 py-3 bg-zinc-50 dark:bg-zinc-800 border-2 border-zinc-100 dark:border-zinc-700 rounded-xl outline-none focus:border-indigo-500 font-bold disabled:opacity-60"
      >
        <option value={HOUSEHOLD_OWNER}>The household</option>
        {!currentListed && (
          <option value={current}>
            {profile.ownerDeviceName?.trim() || "A device"} (not synced recently)
          </option>
        )}
        {(devices ?? []).map((device) => (
          <option key={device.deviceId} value={device.deviceId}>
            {label(device)}
          </option>
        ))}
      </select>
      <p className="text-xs text-zinc-500 dark:text-zinc-400 mt-1 ml-1">
        Only the device a profile belongs to can make it Local to device.
      </p>
      <OfflineNote
        check={check}
        message="Changing who the profile belongs to needs a connection to MyTV."
      />
    </div>
  );
}
