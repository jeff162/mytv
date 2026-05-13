# Architecture

This document provides a compact technical overview of MyTV.
For UI interaction patterns, see `docs/ui-patterns.md`.

## High-level shape

MyTV is a full-stack web application designed for flexibility:

- **Express Backend** (`server.ts`) serving API routes and handling database interactions. Runs via TSX.
- **Frontend App** (`src/`) built with React + Vite.
- **Desktop Wrapper (Electron)** (`electron/main.ts`) an optional deployment target that bundles the server and frontend into a standalone application.
- **Database**: Always SQLite (`mytv.db`); there is no cloud-database mode.

## Authorization Modes

- Controlled by `AUTHORIZATION_REQUIRED=[true|false]` in `.env`. Default unset / `false`.
- **No-Auth (Default)**: Anyone reachable on the network is treated as the synthetic `local` account; users pick from SQLite-backed profiles. The right setup for household self-hosting; pair with Tailscale or similar if you want remote access without exposing the LAN.
- **Firebase-Authenticated**: Every request must carry a valid Firebase Google login. Show data still lives in the same SQLite database — Firebase only supplies authentication and an optional `allowed_users` allowlist (Firestore). Use this mode when hosting MyTV for independent users who must not share data.

## Major Subsystems

### Authentication & Identity Model

MyTV employs a two-tier identity system to support multi-user deployments:

- **Account ID (`accountId`)**: Top-level authorization scope. Equals the Google User ID when Firebase auth is enabled; equals the literal `'local'` when running without authentication.
- **Profile ID (`id`)**: The internal application identifier used to differentiate specific users navigating within the same "account". Resources (Shows, Recommendations, Sources) are strictly mapped to this Profile ID using the `x-profile-id` header.

### Database Schema

The schema is the same regardless of whether Firebase auth is enabled — show data is always in SQLite. Core entities:

- **Profiles**: Represents an end user. Includes `accountId` (used for Firebase integration/linking), `name`, and an `avatar` URL.
- **Shows**: The primary object. Contains TMDB metadata (ID, poster, total seasons/episodes, last or next air date), user watch state (`currentSeason`, `currentEpisode`, `status`), rating, and comments. The cached TMDB blob also carries a server-injected `service` suggestion that prefers the show's current TMDB watch providers for `TMDB_WATCH_REGION` and only falls back to the original network when TMDB has no current availability for that region.
- **Sources**: Represents the streaming services (e.g., Netflix, Hulu) the user has access to. Sources can now also point at one another in two ways: `aliasForSourceId` for true synonyms like `HBO Max` and `Max`, and `providedBySourceId` for channels that ride on top of a base provider like DirecTV, Fubo, or YouTube TV. Availability flows through that chain, so suspending a base provider also suspends the channels mapped to it, while deleting the base provider clears the relationship and leaves the child source standing on its own again.
- **Recommendations**: Hand-curated or received recommendations for new shows, storing title, recommender name, and TMDB context.
- **Contacts**: Stores links to other user profiles to enable sharing or recommending.

### Local App Hosting (Household Instance)

MyTV is designed to run 24/7 on a home network as a multi-user tracker:

- **PM2 Ecosystem Configuration**: Use `ecosystem.config.cjs` to run the server as a resilient background service.
- **mDNS Auto-Discovery**: Uses `multicast-dns`/`bonjour-service` to expose the app as `mytv.local` on the network (or whatever mDNS name is choosed in `.env`).
- **Shared Profiles**: Allows quick account switching per device without complex authentication. Avatars are generated locally using initials.

### Desktop App (Electron)

MyTV implements an optional Electron wrapper to create a standalone desktop executable (acting as a background server):

- **Port Discovery**: Unlike the fixed `PORT=3000` rule for the Node.js dev server/container, when run via Electron, the wrapper dynamically allocates an open port using `net.createServer` to avoid conflicts on desktop systems.
- **Path Resolution**: The wrapper always sets `APP_ROOT_PATH` to the app bundle root (`app.asar` in packaged builds, repo root in dev builds) before importing `server.ts`. The backend uses that explicit contract plus `MYTV_ELECTRON_RUNTIME` to decide whether to boot Vite middleware or serve the built `dist/` files. This avoids a class of packaging bugs where `NODE_ENV` is missing and the packaged app accidentally tries to import dev-only tooling such as `vite`.
- **Desktop Config Loading**: Before importing the server, Electron now loads `.env` from the desktop data directory and, for Windows portable builds, also checks the executable directory for compatibility with older setups. It also defaults desktop runs to `AUTHORIZATION_REQUIRED=false` and stores `mytv.db` / `cache/` under the user-data directory unless the env file explicitly overrides those paths. This keeps mDNS, SQLite, and portable data behavior aligned even when the packaged process starts with a sparse environment.
- **Config-Aware Instance Ownership**: Electron no longer uses a blanket app-wide single-instance lock. Instead it claims three independent localhost coordinators: one for the resolved database path, one for the preferred port, and (when `AUTHORIZATION_REQUIRED` is unset/false) one for the mDNS hostname. That separation matters: two instances must never share a database even if their network addresses differ, and they must never share a port or mDNS name even if their databases differ. On conflict, the running copy is asked to focus its window and the newcomer shows a visible "already running" dialog naming the conflicting resource.
- **Server Hub**: The Electron instance does not present the full user interface inside a `nodeIntegration` isolated window. Instead, it creates a small "Control Window" containing instructions and a link, while launching the user's default browser or serving network clients identically to the standard Node instance.

`src/lib/LibraryContext.tsx` is the single owner of the active profile's shows and sources state on the client. It sits as a peer of `AuthContext` (mounted in `App.tsx`) and exposes `useLibrary()` for any component that needs to read or mutate shows/sources.

**Why this exists:** The library data (shows + sources, plus the cross-referenced "is this show on a suspended source?" flag) is read by half a dozen components — WatchNow, ShowList, RecList, AddShowModal, ShareModal, ServicePicker, SourceManager, UpdateProgressModal, ArchiveModal. Before the context, each component fetched these arrays itself, computed `isSuspended` independently, listened for `mytv-force-refresh-data`, and re-fetched the entire list after every PATCH. WatchNow and ShowList in particular were two parallel applications coupled only by a string event name. The context centralises the fetch, the join, the listener, and the mutation pipeline so each consumer is a pure renderer over shared state.

**What it provides:**

- `shows: AnnotatedShow[]` — `Show` rows with a derived `isSuspended` boolean computed from whether the show's `service` matches a source whose `isActive === 0`. Re-derived via `useMemo` whenever shows or sources change, so toggling a source instantly re-flags every affected show without any per-mutator work.
- `sources: Source[]`, `loading`, `error`, `refetch()`, `refresh()` (TMDB resync + refetch).
- Optimistic mutators: `addShow`, `updateShow`, `deleteShow`, `markWatched`, `restore`, `dismissNotification`, `addSource`, `updateSource`, `deleteSource`. Updates and deletes apply locally first, hit the API, and on failure restore the previous state and re-fetch from the server. Adds skip the optimism (the server assigns the id) and just refetch on success — temp-id replacement complicated the pipeline more than it helped.
- A single subscription to `mytv-force-refresh-data`. After the offline write queue flushes via `api.processSyncQueue()`, the context refetches and every consumer re-renders against the reconciled server state.

**Other component listeners:** `RecList` still subscribes to `mytv-force-refresh-data` for its own concern (recommendations + contacts), which are a separate domain not owned by `LibraryContext`. The intent is *shows + sources state only flows through `LibraryContext`*; components that own other tables (recs, contacts) may run their own subscription against the same event. Building parallel `RecsContext` / `ContactsContext` containers is a reasonable future step if those domains grow more consumers, but it isn't load-bearing today.

### Progressive Web App (PWA) & Offline Availability

- **Vite PWA Plugin & Workbox**: Implements caching strategies so the app UI installs and loads instantly.
- **Local Image Proxy**: To avoid CORS issues and allow offline display, routes starting with `/api/image-proxy` fetch TMDB/JustWatch images and store them locally in a `/cache` directory.
- **Offline Sync & Request Queuing**:
  - **The Context & Problem**: Mobile devices frequently encounter "lie-fi" (where the device thinks it is online via `navigator.onLine`, but the actual server is unreachable or the connection is stalled). We want to ensure a snappy UX where the user can rapid-fire update their watch states, even if they are in a dead zone or a subway with intermittent connectivity.
  - **The Approach (Read)**: Read (`GET`) requests fall back to localStorage (the system caches prior responses) so the interface remains viewable.
  - **The Approach (Write)**: Write (`POST`, `PUT`, `DELETE`, `PATCH`) requests are queued in `localStorage` (`mytv_sync_queue`).
    - If `navigator.onLine` is explicitly false, we queue immediately.
    - If `navigator.onLine` is true but the server might be unreachable, we apply a short timeout (e.g., 2 seconds) to the request. If the request stalls and hits the timeout, we gracefully catch it, queue the operation, and flip an internal "server unreachable" flag. This prevents future interactions from getting stuck on that same 2-5 second delay.
  - **Background Recovery**: Once in the "server unreachable" state, a lightweight background ping runs periodically (using `HEAD` requests to bypass service worker caches) to check if the server is back. We use a short timeout for this ping too. When it succeeds, we replay the synchronization queue.
  - **Graceful UI Updates**: When the sync queue is successfully flushed, we dispatch a custom `mytv-force-refresh-data` event rather than performing a hard `window.location.reload()`. A hard reload interrupts UX (especially if the user is in the middle of typing a recommendation or scrolling). Instead, our lists listen for this event and perform Cache-Busting API calls (`?t=DATETIME`) to fetch the true synced state smoothly.

### Notification System (New Content)

Shows in the "Archived", "Caught Up", or "Watching" state (including those on Suspended services) can automatically surface on the Home page or Library tabs if TMDB signals a newer episode is available. This is evaluated against the `lastAcknowledgedEpisode` string (e.g., `S2E5`) to prevent re-prompting.

**Early Archive/Suspend Notification Rule**:
We apply a shared logic (`hasNewContent` in `src/lib/utils.ts`) across all tabs (Active, Suspended, Archived) to prevent notification fatigue.

1. If a show is manually archived before completion (`status === 'archived'`), we assume the user lost interest and **never** notify them of new episodes.
2. For all shows (including suspended and caught-up archived shows), if the `unwatchedCount` is greater than 1, we quietly drop the "New Releases" badge.
   - *Side effect/Feature*: This ensures that when a completed show gets a new season, the user is notified exactly once (when episode 1 drops). Once episode 2 drops, `unwatchedCount > 1`, so the notification goes quiet until they start watching again.
   - For suspended shows, if the user was already behind when the service was suspended, they won't get bothered by new episode notifications.

### Sharing & Import Bundles

Anything the user can export becomes a "bundle" — a JSON payload tagged with a `type` discriminator at the top level. The same bundle format is used everywhere export/import is offered, and every drop-zone in the UI accepts every bundle type. The user never has to find the "right" import control: paste a friend invite into the data manager or a shows backup into the contacts sheet, and it routes itself.

The known bundle types are:

- `mytv-friend-invite` — a contact's `name` / `profileId` / `secret`, used to add someone to the friend network.
- `mytv-recommendations-file` — an encrypted share of one or more shows from a friend, generated by `/api/share/bundle`. The envelope carries `senderId`, `iv`, `data`, `tag`, and `v: 1`. Legacy bundles predate the `type` field and are inferred from `v === 1` plus the envelope shape — see `parseImportBundle` in `src/lib/bundleUtils.ts`.
- `mytv-backup-shows` — output of `/api/export?type=shows`.
- `mytv-backup-all` — output of `/api/export?type=all`, the full per-profile snapshot (shows, sources, recommendations, contacts, network preferences, profile).

Bundles may be transmitted as raw JSON or wrapped in an ASCII-armored envelope (`-----BEGIN MYTV BUNDLE-----` / `-----END MYTV BUNDLE-----`) for easy copy-paste. `parseImportBundle` is the shared helper that unwraps either form, runs the legacy-type backfill, and hands the caller a tagged object. UI components (notably `DataManager` and `ContactSheet`) call it on every paste/drop and switch on `data.type` to route to the right handler — opening the contact-add modal for invites, calling `api.importShareBundle` for recommendation files, or `api.importData` for backups.

The reason for generalizing the dispatch this way: the original need was distinguishing friend invites from recommendation files (both short enough to paste), and once `parseImportBundle` existed it was trivial to extend to backups too. The cost of accepting any bundle in any drop-zone is one `switch` per import surface; the benefit is the user doesn't have to remember which screen accepts which file.

### Library Integrity

When users search for new shows, the system always queries the user's library first, checking `tmdbId` matches to filter out duplicates before they can be added.

### Build-time constants

`vite.config.ts` injects a small set of `__APP_*__` constants from `package.json` so the bundle ships with the right version and repo URL without hand-edits in components. Currently:

- `__APP_VERSION__` ← `pkg.version` — used by the About modal in Settings.
- `__APP_REPO_URL__` ← `pkg.homepage` — used by the "View on GitHub" link in the same modal.

Type declarations live in `src/vite-env.d.ts`. Adding another constant means three coordinated edits: the `define` block, the `.d.ts`, and the `package.json` field. Don't hardcode versions or repo URLs in JSX — extend this list instead so `package.json` stays the single source of truth.

**Release pipeline coupling**: `.github/workflows/build-electron.yml` fires on tags matching `v*`, so the conventional cut-a-release ritual is:

1. Bump `pkg.version` in `package.json`.
2. Commit and tag (`git tag v0.X.Y`).
3. Push the tag — CI builds Electron installers for macOS / Windows / Linux and attaches them to a GitHub Release.

Because Vite reads `pkg.version` at build time, every installer in that release reports the matching `__APP_VERSION__` in the About modal. Skipping the `package.json` bump but pushing a tag works mechanically (the workflow only checks the tag) but produces installers that disagree with their release name, so don't.

### Pull-to-refresh and portal'd modals

`PullToRefresh` (the wrapper that lives in `App.tsx`) listens for touches on the scroll container and increments `refreshKey` on a successful pull, which re-mounts the active tab. React synthetic events bubble up the **React** tree even when a child is rendered through `ReactDOM.createPortal`, so a touch inside a portal'd modal (`AddShowModal`, `SourceManager`, `DataManager`, the About dialog, ...) would otherwise reach the wrapper and trigger a refresh — which would then unmount the modal as a side-effect of remounting Settings.

`handleTouchStart` in `src/components/PullToRefresh.tsx` filters this out by rejecting any touch whose `target` isn't a DOM descendant of `containerRef.current`. Portal'd content lives in `document.body`, so the `contains()` check naturally excludes it. New modals don't need any per-component opt-out; they just need to use the existing `Portal` helper. Keep the `containerRef.contains(...)` guard in place when modifying that file.
