/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Each profile's share secret, the key for the share codes it sends to
// friends. It is short and kept in ordinary storage on purpose:
// docs/architecture.md, "Share secrets", explains why.

import crypto from "crypto";
import { db } from "./db";
import type { ProfileRow } from "./db/types";

const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
const LENGTH = 8;

export function newShareSecret(): string {
  let secret = "";
  for (let i = 0; i < LENGTH; i++) secret += ALPHABET[crypto.randomInt(ALPHABET.length)];
  return secret;
}

export function isShareSecret(value: unknown): value is string {
  return typeof value === "string" && new RegExp(`^[${ALPHABET}]{${LENGTH}}$`).test(value);
}

export function getProfileShareSecret(profileId: string | undefined): string | null {
  if (!profileId) return null;
  const row = db.prepare("SELECT shareSecret FROM profiles WHERE id = ?").get(profileId) as
    | Pick<ProfileRow, "shareSecret">
    | undefined;
  return row?.shareSecret || null;
}
