/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `authMiddleware` attaches the per-request account/profile pair.
//
// Security model: there is no login. Every request belongs to the
// single `local` account, and the server trusts whichever profile id
// the client sends in `x-profile-id`. "Login" is just the client
// picking a profile. The trusted household network is what makes this
// acceptable; it is not a scheme for untrusted or internet-facing
// hosting (docs/decisions.md, ADR-011 and ADR-013). Clients still send
// an `x-account-id` header, which is ignored.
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

export const authMiddleware = (req: AuthedRequest, _res: Response, next: NextFunction) => {
  let profileId = req.headers["x-profile-id"] as string | undefined;

  // Some routes don't strictly require profileId
  const isProfileOptional = req.path === "/api/profiles" || req.path === "/api/config";

  if (!profileId && !isProfileOptional) {
    const profile = db.prepare("SELECT id FROM profiles LIMIT 1").get() as
      Pick<ProfileRow, "id"> | undefined;
    profileId = profile?.id || "primary-user";
  }

  req.accountId = "local";
  req.profileId = profileId;
  next();
};
