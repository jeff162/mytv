/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `authMiddleware` derives the per-request account/profile pair
// from `x-account-id` / `x-profile-id` headers and asserts the
// pair is consistent with the profiles table.
//
// Security model:
// - Local mode: the server implicitly trusts whatever id the
//   client claims. "Login" is just the client picking a UUID. The
//   trusted-LAN deployment context is what makes this acceptable.
// - Firebase mode: the client validates its own Firebase token
//   and forwards `user.uid` as `x-account-id`. We then enforce
//   that `x-profile-id` (if present) belongs to that account.
//
// Some endpoints (`/api/profiles`, `/api/config`) are profile-
// agnostic — they're called *before* a profile is selected.

import type { Request, Response, NextFunction } from "express";
import { db } from "./db";
import type { ProfileRow } from "./db/types";

// Express 5 types every route param as `string | string[]`, because
// wildcard params (`/{*path}`) arrive as arrays. API routes only use
// named `:id`-style params, which are always single strings, so this
// type narrows them back. Don't put a wildcard param on a route that
// uses this type: its value would be typed as a string but arrive as
// an array.
type NamedRouteParams = Record<string, string>;

export interface AuthedRequest extends Request<NamedRouteParams> {
  accountId?: string;
  profileId?: string;
}

export const authMiddleware = (req: AuthedRequest, res: Response, next: NextFunction) => {
  let accountId = req.headers['x-account-id'] as string | undefined;
  let profileId = req.headers['x-profile-id'] as string | undefined;

  // Some routes don't strictly require profileId
  const isProfileOptional = req.path === '/api/profiles' || req.path === '/api/config';

  if (process.env.AUTHORIZATION_REQUIRED !== 'true' || accountId === 'local') {
    accountId = 'local';
    if (!profileId && !isProfileOptional) {
      const profile = db.prepare("SELECT id FROM profiles LIMIT 1").get() as Pick<ProfileRow, 'id'> | undefined;
      profileId = profile?.id || 'primary-user';
    }

    req.accountId = accountId;
    req.profileId = profileId;
    return next();
  }

  if (!accountId && isProfileOptional) {
    return next();
  }

  if (!accountId) {
    console.log(`[AUTH] Unauthorized: No accountId found`);
    return res.status(401).json({ error: "Unauthorized" });
  }

  // In Firebase mode, accountId is the Firebase UID.
  // Ensure profile belongs to account.
  if (profileId && !isProfileOptional) {
    const profile = db.prepare("SELECT accountId FROM profiles WHERE id = ?").get(profileId) as Pick<ProfileRow, 'accountId'> | undefined;
    if (!profile && req.method !== 'POST') {
      // We might not have created the profile yet if it's the very first request?
    } else if (profile && profile.accountId !== accountId) {
      return res.status(403).json({ error: "Forbidden: profile belongs to different account" });
    }
  }

  req.accountId = accountId;
  req.profileId = profileId;
  next();
};
