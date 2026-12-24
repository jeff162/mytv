/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Who a request acts as.
//
// Security model: there is no login. The server trusts whichever
// profile id the client sends in `x-profile-id`. "Login" is just the
// client picking a profile. The trusted household network is what makes
// this acceptable; it is not a scheme for untrusted or internet-facing
// hosting (docs/decisions.md, ADR-011 and ADR-013).
//
// What is checked is that the request names a profile and that the profile
// exists, because a request for a missing or deleted profile would otherwise
// read nothing and write rows under an id no profile list shows. Each route
// says which check it needs by what it is added through:
// - `profileRoutes`: the route reads or writes a household profile's own
//   data (shows, sources, sync and so on).
// - `syncLogRoutes`: a device syncs a log, which for a registered private
//   profile can only be the household source list's.
// - `householdMemberRoutes`: household sends, which registered private
//   profiles take part in too, by identity only.
// - `optionalHouseholdMember`: a list that leaves out the asking profile
//   when there is one.
// - the router itself: the route is about no one profile (the profile list,
//   a profile named in the path, TMDB lookups).
// A request that fails its check is refused before the handler runs, so it
// changes nothing. Only these give a handler `req.profileId` as a string, so
// a handler cannot use the profile without the check.
// `server/tests/profileCheck.test.ts` checks every route is checked or on
// its list of routes for no one profile.

import type { NextFunction, Request, RequestHandler, Response, Router } from "express";
import { db } from "./db";
import { findHouseholdMember } from "./services/householdShare";
import { takenLocal } from "./services/profileTakeLocal";

// Express 5 types every route param as `string | string[]`, because
// wildcard params (`/{*path}`) arrive as arrays. API routes only use
// named `:id`-style params, which are always single strings, so this
// type narrows them back. Don't put a wildcard param on a route that
// uses this type: its value would be typed as a string but arrive as
// an array.
type NamedRouteParams = Record<string, string>;

export type ParamsRequest = Request<NamedRouteParams>;

export interface ProfileRequest extends ParamsRequest {
  profileId: string;
}

export interface OptionalProfileRequest extends ParamsRequest {
  profileId?: string;
}

type ProfileHandler = (req: ProfileRequest, res: Response, next: NextFunction) => unknown;

function namedProfile(req: Request): string | undefined {
  return req.get("x-profile-id") || undefined;
}

function refuseMissingProfile(res: Response) {
  return res.status(400).json({ error: "Choose a profile first." });
}

/**
 * The answer to a request for a profile this server does not have. A
 * device holding a copy of the profile drops it when the profile was
 * taken local (server/services/profileTakeLocal.ts), and keeps it
 * otherwise.
 */
function refuseUnknownProfile(res: Response, profileId: string) {
  return res.status(404).json({
    error: "This profile isn't on this server.",
    profileNotFound: true,
    ...takenLocal(profileId),
  });
}

function isHouseholdProfile(profileId: string): boolean {
  return Boolean(db.prepare("SELECT 1 FROM profiles WHERE id = ?").get(profileId));
}

type ProfileExists = (profileId: string, req: Request) => boolean;

function checked(exists: ProfileExists, handler: ProfileHandler): RequestHandler<NamedRouteParams> {
  return (req, res, next) => {
    const profileId = namedProfile(req);
    if (!profileId) return refuseMissingProfile(res);
    if (!exists(profileId, req)) return refuseUnknownProfile(res, profileId);
    return handler(Object.assign(req, { profileId }), res, next);
  };
}

type Method = "get" | "post" | "put" | "patch" | "delete";

function checkedRoutes(router: Router, exists: ProfileExists) {
  const add = (method: Method) => (path: string, handler: ProfileHandler) => {
    router[method](path, checked(exists, handler));
  };
  return {
    get: add("get"),
    post: add("post"),
    put: add("put"),
    patch: add("patch"),
    delete: add("delete"),
  };
}

/** Adds routes to `router` that act as a household profile. */
export function profileRoutes(router: Router) {
  return checkedRoutes(router, isHouseholdProfile);
}

/**
 * Adds sync routes to `router` that work on one log. With
 * `?scope=household` that is the household source list's, which a private
 * profile may sync too (server/services/privateProfiles.ts). Its own log is
 * refused like any profile's the server lacks, so its data never gets here.
 */
export function syncLogRoutes(router: Router) {
  return checkedRoutes(
    router,
    (profileId, req) =>
      isHouseholdProfile(profileId) ||
      (req.query.scope === "household" && findHouseholdMember(profileId) != null),
  );
}

/** Adds routes to `router` for household sends, which private profiles make too. */
export function householdMemberRoutes(router: Router) {
  return checkedRoutes(router, (profileId) => findHouseholdMember(profileId) != null);
}

/**
 * Adds the route that adds a profile the server does not have yet
 * (`POST /api/sync/profiles`): the request still has to name it.
 */
export function newProfileRoutes(router: Router) {
  return checkedRoutes(router, () => true);
}

export function optionalHouseholdMember(
  req: OptionalProfileRequest,
  res: Response,
  next: NextFunction,
) {
  const profileId = namedProfile(req);
  if (!profileId) return next();
  if (!findHouseholdMember(profileId)) return refuseUnknownProfile(res, profileId);
  req.profileId = profileId;
  next();
}
