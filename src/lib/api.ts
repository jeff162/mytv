/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import {
  claimQueue,
  createLocalEntityId,
  isQueueRelease,
  queueOfflineRequest,
  queuedRequestProtocol,
  readOfflineQueue,
  releaseQueue,
  rememberGenerations,
  removeQueuedRequest,
  type OfflineRequestOptions,
  type QueuedOfflineRequest,
} from "./offlineQueue";
import type {
  ApiSuccess,
  AppConfig,
  Contact,
  ContactInput,
  DeleteSourceResponse,
  ExportPayload,
  HouseholdLeave,
  HouseholdSourcesStatus,
  HttpsInfo,
  ImportDataResponse,
  Profile,
  ProfileDevice,
  ProfileInput,
  ProfileUpdate,
  Recommendation,
  RecommendationInput,
  RecommendationUpdate,
  SearchResult,
  ShareBundleResponse,
  HouseholdRecipient,
  HouseholdSendResult,
  OfferedShow,
  SentRecommendation,
  ShareImportResponse,
  Show,
  ShowInput,
  ShowUpdate,
  Source,
  SourceInput,
  SourceUpdate,
  TmdbSearchSuggestion,
  TmdbSeasonDetails,
  TmdbShowData,
} from "./types";
import type { RecommenderEntry, RecommenderParentKind, RecommenderRow } from "./recommenders";
import type { EpisodeMarkEdit } from "./episodeMarks";
import type { MediaType } from "./titleIdentity";
import { API_PROTOCOL_HEADER, API_PROTOCOL_VERSION } from "./protocol";
import { STALE_SOURCE_VERSION, type SourceBaseVersions } from "./sourceVersions";
import type { ReleaseStatus } from "./releaseCheck";

// --- API Client Strategy ---
// There is no login: every request carries the active profile's id
// (see server/auth.ts).

let isServerReachable = true;
let pingInterval: any = null;
// Set while the server speaks another API protocol (src/lib/protocol.ts):
// which side needs updating. The page then works as if the server were
// unreachable, writes queued and reads from saved answers, until a reload
// brings the server's build or the server is updated.
let protocolRefusal: "client" | "server" | null = null;
const MUTATING_METHODS = ["POST", "PATCH", "PUT", "DELETE"];
// For requests the server can take minutes over: backups and restores.
const SLOW_REQUEST_TIMEOUT_MS = 120_000;
// For requests the server asks TMDB about before it answers: at least two
// TMDB requests in a row at the server's limit for one
// (TMDB_REQUEST_TIMEOUT_MS in server/services/tmdb.ts).
const TMDB_REQUEST_TIMEOUT_MS = 20_000;
const PING_TIMEOUT_MS = 2000;
const SERVER_UNREACHABLE = "Can't reach the MyTV server. Check your connection and try again.";

// Thrown by an `onlineOnly` request while the server can't be reached, so
// callers can tell it from a refusal by the server.
export class ServerUnreachableError extends Error {
  constructor() {
    super(SERVER_UNREACHABLE);
    this.name = "ServerUnreachableError";
  }
}

// Thrown when a request hit its time limit while the server answers others.
// It may still be carried out.
export class ServerSlowError extends Error {
  constructor(isRead: boolean) {
    super(
      "The MyTV server is taking too long to answer. " +
        (isRead
          ? "Try again in a moment."
          : "This may still go through, so check before trying again."),
    );
    this.name = "ServerSlowError";
  }
}

let runningCheck: Promise<boolean> | null = null;

// Resolves whether the server answers, and updates the offline bar to match,
// so a check run on entering an online-only step updates it too. A failed
// connection or anything but a success, such as a proxy's error page, marks
// the server unreachable. A slow answer alone does not: a server busy for a
// moment is asked once more. Checks asked for at the same time share one.
function checkServerPing(): Promise<boolean> {
  runningCheck ??= checkServer().finally(() => {
    runningCheck = null;
  });
  return runningCheck;
}

async function checkServer(): Promise<boolean> {
  if (!navigator.onLine) return false;
  let answer = await pingServer();
  if (answer === "slow" && isServerReachable) answer = await pingServer();
  if (answer !== "ok" || protocolRefusal) {
    setServerReachable(false);
    return false;
  }
  if (!isServerReachable) {
    console.log("Server is reachable again!");
    setServerReachable(true);
  }
  return true;
}

async function pingServer(): Promise<"ok" | "slow" | "failed"> {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), PING_TIMEOUT_MS);
  try {
    const res = await fetch("/api/config?t=" + Date.now(), {
      method: "HEAD",
      signal: controller.signal,
      cache: "no-store",
    });
    if (res.ok) {
      // A server from before the protocol header counts as older.
      const served = Number(res.headers.get(API_PROTOCOL_HEADER));
      setProtocolRefusal(
        served === API_PROTOCOL_VERSION
          ? null
          : served > API_PROTOCOL_VERSION
            ? "client"
            : "server",
      );
    }
    return res.ok ? "ok" : "failed";
  } catch {
    return controller.signal.aborted ? "slow" : "failed";
  } finally {
    clearTimeout(timeoutId);
  }
}

window.addEventListener("online", () => {
  if (!isServerReachable) {
    checkServerPing();
  }
});

function setProtocolRefusal(update: "client" | "server" | null) {
  if (protocolRefusal === update) return;
  protocolRefusal = update;
  window.dispatchEvent(new CustomEvent("protocol-refusal", { detail: { update } }));
  if (update) setServerReachable(false);
}

// The side a refusal says needs updating, or null when the answer is not the
// server's protocol refusal (refuseOtherProtocol in server/protocol.ts).
function protocolRefusalIn(status: number, text: string): "client" | "server" | null {
  if (status !== 409) return null;
  try {
    const body = JSON.parse(text);
    if (body?.protocolMismatch !== true) return null;
    return body.update === "server" ? "server" : "client";
  } catch {
    return null;
  }
}

function setServerReachable(reachable: boolean) {
  if (isServerReachable === reachable) return;
  isServerReachable = reachable;
  window.dispatchEvent(new CustomEvent("server-reachable-status", { detail: { reachable } }));

  if (!reachable) {
    if (!pingInterval) {
      pingInterval = setInterval(checkServerPing, 5000);
    }
  } else {
    if (pingInterval) {
      clearInterval(pingInterval);
      pingInterval = null;
    }
    // However it was found reachable again, by a ping or by another
    // request's answer, what was queued meanwhile goes first.
    void api.processSyncQueue();
  }
}

// Saved answers are kept per profile, since most lists differ by profile:
// a shared key showed one profile's shows to another after switching
// offline. The query string is left out, so cache-busting `?t=` reads
// share a copy.
export const OFFLINE_COPY_PREFIX = "mytv_fallback_";

function offlineCopyKey(profileId: string, url: string) {
  return `${OFFLINE_COPY_PREFIX}${profileId}:${url.split("?")[0]}`;
}

// Replaces the saved answer for a list the page has changed itself, such as
// shows edited or added while offline, so a reload offline still shows the
// change. Pages call it after each optimistic change and after undoing one.
export function saveOfflineCopy(path: string, data: unknown) {
  const profileId = localStorage.getItem("mytv_profile_id") || "";
  writeOfflineCopy(offlineCopyKey(profileId, path), data);
}

function readOfflineCopy(path: string): unknown {
  const profileId = localStorage.getItem("mytv_profile_id") || "";
  return parseJson(localStorage.getItem(offlineCopyKey(profileId, path)));
}

function parseJson(text: string | null): unknown {
  try {
    return JSON.parse(text ?? "null");
  } catch {
    return null;
  }
}

function writeOfflineCopy(key: string, data: unknown) {
  try {
    localStorage.setItem(key, JSON.stringify(data));
  } catch (e) {
    // Storage full: the answer or change still shows; a reload offline may not.
    console.warn(`Could not save the offline copy ${key}`, e);
  }
}

function isMutatingRequest(method: string | undefined): boolean {
  return method ? MUTATING_METHODS.includes(method.toUpperCase()) : false;
}

function serializeOfflineOptions(
  options: RequestInit,
  headers: Record<string, string>,
): OfflineRequestOptions {
  return {
    method: options.method,
    headers,
    body: typeof options.body === "string" ? options.body : undefined,
  };
}

// Offline, a write is queued to replay when the server is back, and a read
// answers from the last response saved for that path. `onlineOnly` is for
// requests that mean nothing unless the server answers now: making a share
// code, a search, a backup import or export, deleting all data. Replaying
// one later would act after the user was told the outcome, and a saved
// answer would be stale or for a different request. Those throw
// ServerUnreachableError instead. `timeoutMs` is for requests the server
// takes a while over, such as a restore.
//
// A request that hits its time limit does not mean the server is offline;
// checkServerPing decides that.
// - A write is queued at once, so it is safe whatever the check finds, and
//   sent again if the server answers. It may have been applied the first
//   time, which the queue allows for (offlineQueue.ts).
// - A read answers from the saved copy. With none it throws, since an empty
//   list would read as having nothing.
// - An `onlineOnly` request throws ServerSlowError.
async function fetchWithAuth(
  url: string,
  options: RequestInit = {},
  { onlineOnly = false, timeoutMs = 5000 }: { onlineOnly?: boolean; timeoutMs?: number } = {},
) {
  const profileId = localStorage.getItem("mytv_profile_id") || "";
  const startedAt = Date.now();

  const headers: any = {
    ...options.headers,
    "Content-Type": "application/json",
  };

  if (profileId) headers["x-profile-id"] = profileId;
  headers[API_PROTOCOL_HEADER] = String(API_PROTOCOL_VERSION);

  const isGet = !options.method || options.method === "GET";
  const fallbackKey = offlineCopyKey(profileId, url);

  // What a request gets while the server can't be reached: see above.
  // A read with nothing saved answers empty, or throws for `throwUncached`.
  const unreachableResult = (throwUncached = false) => {
    if (onlineOnly) throw new ServerUnreachableError();
    if (isMutatingRequest(options.method)) {
      console.log("Queueing offline request:", url);
      const item = queueRequest();
      window.dispatchEvent(new CustomEvent("offline-action-queued"));
      return { success: true, offline: true, id: item.id };
    }
    return savedAnswer(throwUncached);
  };

  const savedAnswer = (throwUncached: boolean) => {
    const cached = localStorage.getItem(fallbackKey);
    if (cached) {
      try {
        return JSON.parse(cached);
      } catch {
        return [];
      }
    }
    if (throwUncached) throw new Error("Offline and no cached response available");
    return [];
  };

  const timedOutResult = async () => {
    if (!onlineOnly && isMutatingRequest(options.method)) {
      const item = queueRequest();
      void checkServerPing().then((answers) => {
        if (answers) void api.processSyncQueue();
        else window.dispatchEvent(new CustomEvent("offline-action-queued"));
      });
      return { success: true, offline: true, id: item.id };
    }
    if (!(await checkServerPing())) return unreachableResult();
    if (!onlineOnly && localStorage.getItem(fallbackKey)) return savedAnswer(true);
    throw new ServerSlowError(isGet);
  };

  const queueRequest = () =>
    queueOfflineRequest(url, serializeOfflineOptions(options, headers), profileId, startedAt);

  if (!navigator.onLine || !isServerReachable) {
    if (onlineOnly || isMutatingRequest(options.method) || isGet) return unreachableResult();
  }

  // While older writes wait in the queue, a new one waits behind them, so it
  // can't be overtaken by an older edit of the same thing.
  if (!onlineOnly && isMutatingRequest(options.method) && readOfflineQueue().length > 0) {
    const item = queueRequest();
    void api.processSyncQueue();
    return { success: true, offline: true, id: item.id };
  }

  let response;
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), timeoutMs);

  try {
    response = await fetch(url, { ...options, headers, signal: controller.signal });
    clearTimeout(timeoutId);
  } catch (e: any) {
    clearTimeout(timeoutId);
    if (controller.signal.aborted && navigator.onLine) return timedOutResult();
    if (!navigator.onLine || e instanceof TypeError || e.name === "AbortError") {
      console.log("Fetch failed, entering unreachable state");
      setServerReachable(false);
      if (onlineOnly || isMutatingRequest(options.method) || isGet) return unreachableResult();
    }
    throw e;
  }

  if (profileId) rememberGenerations(profileId, response.headers);
  const text = await response.text();

  // The server speaks another protocol: nothing was done, so the request is
  // handled as if the server were unreachable, and the bar offers the fix.
  const refusal = protocolRefusalIn(response.status, text);
  if (refusal) {
    setProtocolRefusal(refusal);
    if (onlineOnly) throw new Error(JSON.parse(text).error);
    return unreachableResult();
  }

  // A 502, 503 or 504 without the server's JSON error is not from MyTV: a
  // reverse proxy such as Caddy answering while MyTV is down. Treat it as
  // unreachable. The server's own errors are JSON, such as its 502 when TMDB
  // fails.
  if ([502, 503, 504].includes(response.status) && !parseJsonObject(text)) {
    console.log(`Gateway error ${response.status}, entering unreachable state`);
    setServerReachable(false);
    if (onlineOnly || isMutatingRequest(options.method) || isGet) return unreachableResult(true);
  } else if (!isServerReachable) {
    setServerReachable(true);
  }

  if (!response.ok) {
    try {
      const error = JSON.parse(text);
      if (error.profileNotFound === true) reportProfileGone(profileId, error.takenLocal === true);
      const err = new Error(error.error || "Request failed") as any;
      Object.assign(err, error);
      throw err;
    } catch (e: any) {
      // 409 is a conflict the caller resolves, such as a stale show
      // progress edit, and 404 an edit of a row deleted elsewhere, so both
      // keep the server's error fields. A refused share code's error is
      // written for the user.
      if (
        e.unrecognizedProfileId ||
        e.senderName ||
        e.refusedCode ||
        ([404, 409].includes(response.status) && e.error)
      )
        throw e;
      console.error(`API Error (${response.status}) at ${url}:`, text.slice(0, 500));
      throw new Error(
        `Server returned ${response.status}: ${text.slice(0, 50) || "Check console"}`,
      );
    }
  }

  try {
    const data = JSON.parse(text);
    if (!onlineOnly && isGet) writeOfflineCopy(fallbackKey, data);
    return data;
  } catch (e) {
    // A body that is not JSON is an error, not an empty answer: either the
    // server is mid-restart and serving its `<title>Starting Server...</title>`
    // placeholder (transient), or something upstream is broken. Answering
    // `[]` would render an empty list where the user should see an error or
    // a retry; a caller that wants the empty list catches and makes one.
    if (text.includes("<title>Starting Server...</title>")) {
      throw new Error("Server is starting or restarting, please wait a moment and try again.");
    }
    console.error(`Failed to parse JSON from ${url}:`, text.slice(0, 500));
    throw new Error("Invalid server response format");
  }
}

// How long one queued request may take on replay before the replay stops and
// the server is checked. A tab holds the queue for twice that, renewed per
// request, so a tab closed mid-replay frees it soon after.
const REPLAY_TIMEOUT_MS = 6000;
const QUEUE_CLAIM_MS = REPLAY_TIMEOUT_MS * 2;
// When to go on with a replay stopped by a slow answer or a failure that may
// pass. Nothing else would start it: the server never counted as unreachable.
const REPLAY_RETRY_MS = 5000;
let replayRetry: ReturnType<typeof setTimeout> | null = null;

// Saves waiting: the server answers but goes on failing, or being too slow
// for, the first queued request, so everything behind it waits as well. The
// offline bar would not show, since the server is reachable, so once this has
// lasted SAVES_WAITING_NOTICE_MS the bar says so until a replay gets past it.
// Timed on the monotonic clock, since the wall clock can step.
const SAVES_WAITING_NOTICE_MS = 15_000;
let replayStuckSince: number | null = null;
let savesWaiting = false;

function noteReplayStuck(stuck: boolean) {
  if (!stuck) replayStuckSince = null;
  else replayStuckSince ??= performance.now();
  const waiting =
    replayStuckSince !== null && performance.now() - replayStuckSince >= SAVES_WAITING_NOTICE_MS;
  if (waiting === savesWaiting) return;
  savesWaiting = waiting;
  window.dispatchEvent(new CustomEvent("saves-waiting"));
}

async function retryReplay() {
  if (replayRetry || !(await checkServerPing()) || replayRetry) return;
  replayRetry = setTimeout(() => {
    replayRetry = null;
    if (isServerReachable) void api.processSyncQueue();
  }, REPLAY_RETRY_MS);
}

// The server no longer has the profile a request named: deleted on another
// device, taken local by the device that made it, or gone with a restore.
// AuthContext leaves the profile when it is the one this page uses, and says
// why.
export const PROFILE_GONE_EVENT = "mytv-profile-gone";
export type ProfileGone = { profileId: string; takenLocal: boolean };

function reportProfileGone(profileId: string, takenLocal: boolean) {
  if (!profileId) return;
  const detail: ProfileGone = { profileId, takenLocal };
  window.dispatchEvent(new CustomEvent(PROFILE_GONE_EVENT, { detail }));
}

// Set while this tab replays; claimQueue keeps other tabs out.
let isProcessingQueue = false;

// Why the server refused a queued change, which the user is told.
//   stale: a progress or Want to Watch change, made from a position another
//     device has moved since.
//   staleSource: a source change, made from a version of the source another
//     device has changed since.
//   deleted: an edit of a row deleted elsewhere since.
//   restored: made before the profile's data, or the household source list,
//     was restored or wiped on the server.
//   outdated: made under an older API protocol with no conversion step.
//   profileGone: made for a profile the server no longer has.
//   refused: any other refusal.
export type ReplayRefusal =
  "stale" | "staleSource" | "deleted" | "restored" | "outdated" | "profileGone" | "refused";

// What became of one replayed request: sent (or already applied before),
// refused, or left queued, because the server can't be reached, took too
// long, failed on it for now or wants an update first.
type ReplayOutcome = "sent" | "unreachable" | "slow" | "failed" | "held" | ReplayRefusal;

// What `offline-sync-complete` carries: how many queued changes were
// refused, by reason.
export type ReplayRefusals = Partial<Record<ReplayRefusal, number>>;

// Another tab finishing its replay may leave changes this tab queued while
// it held the queue.
window.addEventListener("storage", (event) => {
  if (!isQueueRelease(event)) return;
  if (readOfflineQueue().length > 0) void api.processSyncQueue();
  else noteReplayStuck(false);
});

async function replayQueuedRequest(item: QueuedOfflineRequest): Promise<ReplayOutcome> {
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), REPLAY_TIMEOUT_MS);
  let response: Response;
  let text: string;
  try {
    // Sent as the protocol it was written under, which reading the queue has
    // brought up to this build's where a conversion exists
    // (upgradeQueuedRequest).
    response = await fetch(item.url, {
      ...item.options,
      headers: {
        ...item.options.headers,
        [API_PROTOCOL_HEADER]: String(queuedRequestProtocol(item)),
      },
      signal: controller.signal,
    });
    text = await response.text();
  } catch {
    return controller.signal.aborted ? "slow" : "unreachable";
  } finally {
    clearTimeout(timeoutId);
  }

  const body = parseJsonObject(text);
  if (!body) {
    // MyTV answers in JSON, its failures too (server/api.ts). A gateway
    // error or a success without it came from something else, a proxy
    // answering while MyTV is down, so the request has not been seen; any
    // other error without it is MyTV finding no route for the request,
    // which sending it again won't change.
    return response.ok || [502, 503, 504].includes(response.status) ? "unreachable" : "refused";
  }
  if (response.ok) return "sent";
  // MyTV failed on the request in a way that may pass, such as a full disk,
  // so it stays first in the queue to send again. Any other failure would
  // only fail again, so it is refused below rather than holding up every
  // change queued behind it.
  if (response.status >= 500 && body.retry === true) return "failed";

  const refusal = protocolRefusalIn(response.status, text);
  if (refusal) {
    // The server speaks this build's protocol but the request is older, so
    // no reload can bring a conversion for it. Otherwise one side needs
    // updating, and the request waits for it.
    if (refusal === "client" && body.protocol === API_PROTOCOL_VERSION) return "outdated";
    setProtocolRefusal(refusal);
    return "held";
  }
  if (body.generationChanged === true) return "restored";
  if (body.profileNotFound === true) {
    reportProfileGone(item.options.headers?.["x-profile-id"] ?? "", body.takenLocal === true);
    return "profileGone";
  }
  if (response.status === 404) return "deleted";
  if (body.error === "stale show progress version" || body.error === "stale show watch later") {
    return alreadyApplied(item, body.show, ["currentSeason", "currentEpisode", "status"])
      ? "sent"
      : "stale";
  }
  if (Object.values(STALE_SOURCE_VERSION).includes(body.error)) {
    const sent = Object.keys(parseJsonObject(item.options.body ?? "") ?? {});
    return alreadyApplied(
      item,
      body.source,
      sent.filter((field) => field !== "baseVersions"),
    )
      ? "sent"
      : "staleSource";
  }
  console.error(`Queued ${item.options.method} ${item.url} was refused:`, text.slice(0, 500));
  return "refused";
}

// A stale refusal of a change the row already holds in [fields]: its first
// send was applied but not answered in time, and this is the same change
// again.
function alreadyApplied(item: QueuedOfflineRequest, row: unknown, fields: string[]): boolean {
  const sent = parseJsonObject(item.options.body ?? "");
  if (!sent || !row || typeof row !== "object") return false;
  const held = row as Record<string, unknown>;
  return fields.every((field) => sent[field] === undefined || sent[field] === held[field]);
}

function parseJsonObject(text: string): Record<string, any> | null {
  try {
    const parsed = JSON.parse(text);
    return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

// The fields a household send carries, without the rest of the show row.
function offeredShow({
  id,
  title,
  service,
  mediaType,
  tmdbId,
  posterUrl,
}: OfferedShow): OfferedShow {
  return { id, title, service, mediaType, tmdbId, posterUrl };
}

export const api = {
  // Sends the offline queue in order (src/lib/offlineQueue.ts), each request
  // removed once the server has answered it, until it is empty or the server
  // can't be reached. Runs whenever the server is found reachable, and when
  // a write is queued behind others while it is. `offline-sync-complete`
  // then tells the page to refetch, with what was refused.
  async processSyncQueue() {
    if (isProcessingQueue || !claimQueue(QUEUE_CLAIM_MS)) return;
    isProcessingQueue = true;
    const refused: ReplayRefusals = {};
    let answered = 0;
    let retryLater = false;
    try {
      const tried = new Set<string>();
      for (let item = readOfflineQueue()[0]; item; item = readOfflineQueue()[0]) {
        // Removing it failed (storage full, say): stop rather than resend.
        if (tried.has(item.id)) break;
        tried.add(item.id);
        claimQueue(QUEUE_CLAIM_MS);
        const outcome = await replayQueuedRequest(item);
        if (outcome === "unreachable") {
          setServerReachable(false);
          break;
        }
        if (outcome === "slow" || outcome === "failed") {
          retryLater = true;
          break;
        }
        if (outcome === "held") break;
        removeQueuedRequest(item.id);
        answered += 1;
        if (outcome !== "sent") refused[outcome] = (refused[outcome] ?? 0) + 1;
      }
    } catch (e) {
      console.error("Error processing sync queue", e);
    } finally {
      isProcessingQueue = false;
      releaseQueue();
    }
    // One that got past a request starts the wait again.
    if (answered > 0 || !retryLater) noteReplayStuck(false);
    if (retryLater) {
      noteReplayStuck(true);
      void retryReplay();
    }
    if (answered > 0) {
      window.dispatchEvent(new CustomEvent("offline-sync-complete", { detail: { refused } }));
    }
  },
  async getShows(): Promise<Show[]> {
    return fetchWithAuth(`/api/shows?t=${Date.now()}`);
  },
  async addShow(show: ShowInput): Promise<Show> {
    const input = { ...show, id: show.id || createLocalEntityId("show") };
    return fetchWithAuth("/api/shows", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  // `baseProgressVersion` is the show's progressVersion as this page last
  // saw it. Send it with progress changes so the server can reject the
  // edit if another device has moved the progress since.
  async updateShow(
    id: string,
    updates: ShowUpdate,
    baseProgressVersion?: number,
    marks: EpisodeMarkEdit[] = [],
  ): Promise<ApiSuccess & { refusedMarks?: number }> {
    const body = {
      ...updates,
      ...(baseProgressVersion == null ? {} : { baseVersions: { progress: baseProgressVersion } }),
      ...(marks.length === 0 ? {} : { marks }),
    };
    return fetchWithAuth(`/api/shows/${id}`, {
      method: "PATCH",
      body: JSON.stringify(body),
    });
  },
  async deleteShow(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/shows/${id}`, {
      method: "DELETE",
    });
  },
  async getRecommendations(): Promise<Recommendation[]> {
    return fetchWithAuth(`/api/recommendations?t=${Date.now()}`);
  },
  async addRecommendation(rec: RecommendationInput): Promise<Recommendation> {
    const input = { ...rec, id: rec.id || createLocalEntityId("recommendation") };
    return fetchWithAuth("/api/recommendations", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  async updateRecommendation(id: string, updates: RecommendationUpdate): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/recommendations/${id}`, {
      method: "PATCH",
      body: JSON.stringify(updates),
    });
  },
  // Asks the server to fetch and store a recommendation's TMDB details.
  // Not queued offline: the card simply tries again next time.
  async fillRecommendationDetails(id: string): Promise<{ tmdbData: TmdbShowData }> {
    return fetchWithAuth(
      `/api/recommendations/${id}/details`,
      { method: "POST" },
      { onlineOnly: true, timeoutMs: TMDB_REQUEST_TIMEOUT_MS },
    );
  },
  async deleteRecommendation(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/recommendations/${id}`, {
      method: "DELETE",
    });
  },
  // `service` is the source the show will be watched on, or null for none.
  // `showId` is the id the new show gets, made by the caller so it can list
  // the show at once. Offline the request is queued and answers `offline`.
  async acceptRecommendation(
    id: string,
    showId: string,
    service: string | null,
  ): Promise<{ success: true; showId?: string; offline?: true }> {
    return fetchWithAuth(`/api/recommendations/${id}/accept`, {
      method: "POST",
      body: JSON.stringify({ id: showId, service }),
    });
  },
  async searchShow(title: string): Promise<SearchResult> {
    return fetchWithAuth(
      "/api/search",
      { method: "POST", body: JSON.stringify({ title }) },
      { onlineOnly: true, timeoutMs: TMDB_REQUEST_TIMEOUT_MS },
    );
  },
  // The suggestion the user picked, by its media type and TMDB id.
  async getSearchResult(mediaType: MediaType, tmdbId: number): Promise<SearchResult> {
    return fetchWithAuth(
      `/api/search/${mediaType}/${tmdbId}`,
      {},
      { onlineOnly: true, timeoutMs: TMDB_REQUEST_TIMEOUT_MS },
    );
  },
  async searchSuggestions(query: string): Promise<{ results: TmdbSearchSuggestion[] }> {
    return fetchWithAuth(
      `/api/tmdb/search?q=${encodeURIComponent(query)}`,
      {},
      { onlineOnly: true, timeoutMs: TMDB_REQUEST_TIMEOUT_MS },
    );
  },
  // Slow when many titles are out of date, or while another refresh runs.
  async refreshShows({ all = false } = {}): Promise<{ success: true; updatedCount: number }> {
    return fetchWithAuth(
      "/api/shows/refresh",
      { method: "POST", body: JSON.stringify({ all }) },
      { onlineOnly: true, timeoutMs: SLOW_REQUEST_TIMEOUT_MS },
    );
  },
  async getSeasonDetails(
    tmdbId: number | string,
    seasonNumber: number | string,
  ): Promise<TmdbSeasonDetails> {
    return fetchWithAuth(
      `/api/tmdb/show/${tmdbId}/season/${seasonNumber}`,
      {},
      { timeoutMs: TMDB_REQUEST_TIMEOUT_MS },
    );
  },

  async getSources(): Promise<Source[]> {
    return fetchWithAuth(`/api/sources?t=${Date.now()}`);
  },
  async addSource(source: SourceInput): Promise<Source> {
    const input = { ...source, id: source.id || createLocalEntityId("source") };
    return fetchWithAuth("/api/sources", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  async updateSource(
    id: string,
    updates: SourceUpdate,
    baseVersions: Partial<SourceBaseVersions>,
  ): Promise<ApiSuccess | { status: string }> {
    return fetchWithAuth(`/api/sources/${id}`, {
      method: "PATCH",
      body: JSON.stringify({ ...updates, baseVersions }),
    });
  },
  async deleteSource(id: string): Promise<DeleteSourceResponse> {
    return fetchWithAuth(`/api/sources/${id}`, {
      method: "DELETE",
    });
  },

  // Refused rather than queued offline: a queued send would report success
  // now and could fail on replay with nobody told.
  async sendLocalRecommendations(
    shows: OfferedShow[],
    recipientProfileIds: string[],
  ): Promise<HouseholdSendResult> {
    return fetchWithAuth(
      "/api/share/send-local",
      {
        method: "POST",
        body: JSON.stringify({ shows: shows.map(offeredShow), recipientProfileIds }),
      },
      { onlineOnly: true },
    );
  },

  // Which of the shows each household recipient already has, by show id,
  // as a send would leave them out.
  async checkHouseholdRecipients(
    shows: OfferedShow[],
    recipientProfileIds: string[],
  ): Promise<{ recipients: Array<{ profileId: string; has: string[] }> }> {
    return fetchWithAuth(
      "/api/share/household-check",
      {
        method: "POST",
        body: JSON.stringify({ shows: shows.map(offeredShow), recipientProfileIds }),
      },
      { onlineOnly: true },
    );
  },

  // Everyone the active profile can send to, private profiles included.
  async getHouseholdRecipients(): Promise<HouseholdRecipient[]> {
    return fetchWithAuth(`/api/share/recipients?t=${Date.now()}`, {}, { onlineOnly: true });
  },

  // Removes a private profile's registration, for a device that is gone.
  async removePrivateProfile(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(
      `/api/share/private-profiles/${encodeURIComponent(id)}`,
      { method: "DELETE" },
      { onlineOnly: true },
    );
  },

  async getPendingRecommendations(): Promise<any[]> {
    return fetchWithAuth(`/api/share/inbox?t=${Date.now()}`);
  },

  async getSentRecommendations(): Promise<SentRecommendation[]> {
    return fetchWithAuth(`/api/share/sent?t=${Date.now()}`, {}, { onlineOnly: true });
  },

  // Records that the shows went to the tagged friends, once the code has
  // been copied. Refused rather than queued offline, like the code itself.
  async recordSentShares(
    showIds: string[],
    contactIds: string[],
  ): Promise<{ success: true; sent: SentRecommendation[] }> {
    return fetchWithAuth(
      "/api/share/sent",
      {
        method: "POST",
        body: JSON.stringify({ showIds, contactIds }),
      },
      { onlineOnly: true },
    );
  },

  // Accept and decline act on a send the server owns, and the answer (what
  // was skipped, or that it was handled elsewhere) matters now, so they are
  // refused rather than queued while the server can't be reached.
  async acceptPendingRecommendation(
    id: string,
  ): Promise<{ success: true; importedCount: number; skippedCount: number }> {
    return fetchWithAuth(`/api/share/inbox/${id}/accept`, { method: "POST" }, { onlineOnly: true });
  },

  async declinePendingRecommendation(id: string): Promise<{ success: true }> {
    return fetchWithAuth(
      `/api/share/inbox/${id}/decline`,
      { method: "POST" },
      { onlineOnly: true },
    );
  },
  async getRecommenders(): Promise<RecommenderRow[]> {
    return fetchWithAuth(`/api/recommenders?t=${Date.now()}`);
  },
  // Saves a show's or recommendation's whole "Recommended by" list; the
  // server works out what to add and remove.
  async setRecommenders(
    parentKind: RecommenderParentKind,
    parentId: string,
    recommenders: RecommenderEntry[],
  ): Promise<RecommenderRow[]> {
    return fetchWithAuth(`/api/recommenders/${parentKind}/${encodeURIComponent(parentId)}`, {
      method: "PUT",
      body: JSON.stringify({ recommenders }),
    });
  },
  // Links rows to a friend, or with null keeps each as its name.
  async relinkRecommenders(ids: string[], contactId: string | null): Promise<RecommenderRow[]> {
    return fetchWithAuth("/api/recommenders/relink", {
      method: "POST",
      body: JSON.stringify({ ids, contactId }),
    });
  },
  async getContacts(): Promise<Contact[]> {
    return fetchWithAuth(`/api/contacts?t=${Date.now()}`);
  },
  async getContactSuggestions(): Promise<string[]> {
    return fetchWithAuth(`/api/contacts/suggestions?t=${Date.now()}`);
  },
  async addContact(contact: ContactInput): Promise<Contact> {
    const input = { ...contact, id: contact.id || createLocalEntityId("contact") };
    return fetchWithAuth("/api/contacts", {
      method: "POST",
      body: JSON.stringify(input),
    });
  },
  async updateContact(id: string, updates: { name: string }): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/contacts/${id}`, {
      method: "PATCH",
      body: JSON.stringify(updates),
    });
  },
  async deleteContact(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/contacts/${id}`, {
      method: "DELETE",
    });
  },
  async generateShareBundle(showIds: string[], senderName: string): Promise<ShareBundleResponse> {
    return fetchWithAuth(
      "/api/share/bundle",
      {
        method: "POST",
        body: JSON.stringify({ showIds, senderName }),
      },
      { onlineOnly: true },
    );
  },
  async importShareBundle(
    payload: string | object,
    dryRun?: boolean,
  ): Promise<ShareImportResponse> {
    return fetchWithAuth(
      "/api/share/import",
      { method: "POST", body: JSON.stringify({ payload, dryRun }) },
      { onlineOnly: true },
    );
  },

  async exportData(type: "all" | "shows" | "full" = "all"): Promise<ExportPayload> {
    return fetchWithAuth(
      `/api/export?type=${type}`,
      {},
      { onlineOnly: true, timeoutMs: SLOW_REQUEST_TIMEOUT_MS },
    );
  },

  // A share code's JSON (server/services/share.ts), saved as a file.
  async exportRecommendations(): Promise<Record<string, unknown>> {
    return fetchWithAuth(
      "/api/export/recommendations",
      { method: "POST" },
      { onlineOnly: true, timeoutMs: SLOW_REQUEST_TIMEOUT_MS },
    );
  },

  // `backup` must be the parsed file untouched: the server checks its
  // integrity hash. Import options travel beside it, never inside it.
  async importData(
    backup: ExportPayload,
    options: { strategy: "replace" | "additive" | "recommendations"; recommenderName: string },
  ): Promise<ImportDataResponse> {
    return fetchWithAuth(
      "/api/import",
      { method: "POST", body: JSON.stringify({ backup, ...options }) },
      { onlineOnly: true, timeoutMs: SLOW_REQUEST_TIMEOUT_MS },
    );
  },

  async clearData(): Promise<ApiSuccess> {
    return fetchWithAuth(
      "/api/data",
      { method: "DELETE" },
      { onlineOnly: true, timeoutMs: SLOW_REQUEST_TIMEOUT_MS },
    );
  },

  // --- Profile / config endpoints ---
  // Used by AuthContext. `getConfig` and `getProfiles` benefit from
  // fetchWithAuth's offline cache (`mytv_fallback_*`); profile
  // mutations get queued for replay when offline.
  async getConfig(): Promise<AppConfig> {
    return fetchWithAuth("/api/config");
  },
  // The certificate of the server's Caddy, for the certificate panel. Online only, since a saved
  // answer could offer a certificate the server no longer has.
  async getHttps(): Promise<HttpsInfo> {
    return fetchWithAuth("/api/https", {}, { onlineOnly: true });
  },
  // Dismisses the notice that the certificate changed (server/caddyRootChange.ts). Refused with a 409
  // when the server's certificate is no longer `sha256`.
  async acknowledgeCertificate(sha256: string): Promise<HttpsInfo> {
    return fetchWithAuth(
      "/api/https/acknowledge-certificate",
      { method: "POST", body: JSON.stringify({ sha256 }) },
      { onlineOnly: true },
    );
  },
  // Looking for new MyTV releases (server/routes/releaseCheck.ts). Online only: it is the server's
  // setting, and a change replayed later could undo someone else's.
  async getReleaseStatus(): Promise<ReleaseStatus> {
    return fetchWithAuth("/api/release-check", {}, { onlineOnly: true });
  },
  async setReleaseCheckEnabled(enabled: boolean): Promise<ReleaseStatus> {
    return fetchWithAuth(
      "/api/release-check",
      { method: "PUT", body: JSON.stringify({ enabled }) },
      { onlineOnly: true },
    );
  },
  // Longer than the server waits for GitHub.
  async checkForRelease(): Promise<ReleaseStatus> {
    return fetchWithAuth(
      "/api/release-check/now",
      { method: "POST" },
      { onlineOnly: true, timeoutMs: 15_000 },
    );
  },
  // Any failure answers from the saved copy, not only an unreachable server:
  // with no list, the page would leave the active profile.
  async getProfiles(): Promise<Profile[]> {
    try {
      return await fetchWithAuth("/api/profiles");
    } catch (e) {
      const saved = readOfflineCopy("/api/profiles");
      if (!Array.isArray(saved)) throw e;
      console.warn("Profiles fetch failed, using the saved copy", e);
      return saved;
    }
  },
  async createProfile(input: ProfileInput): Promise<Profile> {
    const profile = { ...input, id: input.id || createLocalEntityId("profile") };
    return fetchWithAuth("/api/profiles", {
      method: "POST",
      body: JSON.stringify(profile),
    });
  },
  async updateProfile(id: string, updates: ProfileUpdate): Promise<Profile> {
    return fetchWithAuth(`/api/profiles/${id}`, {
      method: "PATCH",
      body: JSON.stringify(updates),
    });
  },
  async getProfileDevices(id: string): Promise<ProfileDevice[]> {
    return fetchWithAuth(
      `/api/profiles/${encodeURIComponent(id)}/devices?t=${Date.now()}`,
      {},
      { onlineOnly: true },
    );
  },
  // Gives the profile to a device, or leaves it unowned with null.
  async setProfileOwner(id: string, deviceId: string | null): Promise<Profile> {
    return fetchWithAuth(
      `/api/profiles/${encodeURIComponent(id)}/owner`,
      { method: "PUT", body: JSON.stringify({ deviceId }) },
      { onlineOnly: true },
    );
  },
  async deleteProfile(id: string): Promise<ApiSuccess> {
    return fetchWithAuth(`/api/profiles/${id}`, {
      method: "DELETE",
    });
  },

  // Joining or leaving the household source list moves the profile's
  // sources on the server, so both need the server now.
  async getHouseholdSources(profileId: string): Promise<HouseholdSourcesStatus> {
    return fetchWithAuth(
      `/api/profiles/${profileId}/household-sources?t=${Date.now()}`,
      {},
      { onlineOnly: true },
    );
  },
  async setHouseholdSources(
    profileId: string,
    useHouseholdSources: boolean,
    householdLeave?: HouseholdLeave,
  ): Promise<Profile> {
    // Changes made offline belong to the list in use when they were made,
    // so they go first.
    await api.processSyncQueue();
    if (readOfflineQueue().length > 0) {
      throw new Error("Changes made offline haven't reached MyTV yet. Try again in a moment.");
    }
    return fetchWithAuth(
      `/api/profiles/${profileId}/household-sources`,
      { method: "PUT", body: JSON.stringify({ useHouseholdSources, householdLeave }) },
      { onlineOnly: true },
    );
  },

  isServerReachable(): boolean {
    return isServerReachable;
  },
  // Which side needs updating while the server speaks another protocol.
  protocolRefusal(): "client" | "server" | null {
    return protocolRefusal;
  },
  // Whether queued saves have waited a while on a server that answers but
  // can't take them (noteReplayStuck). `saves-waiting` fires when it changes.
  savesWaiting(): boolean {
    return savesWaiting;
  },
  // Checks now instead of waiting for the next scheduled ping, for the
  // offline bar's retry. Resolves whether the server answered.
  recheckServer(): Promise<boolean> {
    return checkServerPing();
  },
};

export type { AppConfig };
