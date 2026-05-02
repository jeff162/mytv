# Architecture

This document provides a compact technical overview of MyTV.
For UI interaction patterns, see `docs/ui-patterns.md`.

## High-level shape
MyTV is a full-stack web application designed for flexibility:
- **Express Backend** (`server.ts`) serving API routes and handling database interactions. Runs via TSX.
- **React + Vite Frontend** (`src/`) for the user interface.
- **Database**: SQLite for local persistence, or Firebase for cloud deployment.

## Dual-Mode Support
- Controlled by `LOCAL_DB_MODE=[true|false]` in `.env`
- **Local Mode (Default)**: Uses SQLite (`mytv.db`) and local profile management. API requests are scoped via `x-user-id` headers.
- **Firebase Mode**: Uses `firebase-applet-config.json` to reach Firebase Auth and Firestore.

## Major Subsystems

### Authentication & Identity Model
MyTV employs a two-tier identity system to support multi-user deployments within a single environment either locally or hosted in Firebase:
- **Account ID (`accountId`)**: Represents the top-level authorization constraint (the Google User ID when using Firebase). In local deployments without authentication, a hardcoded string (e.g., `'local'`) is used.
- **Profile ID (`id`)**: The internal application identifier used to differentiate specific users navigating within the same "account". Resources (Shows, Recommendations, Sources) are strictly mapped to this Profile ID using the `x-user-id` header or Firestore rules.

### Database Schema
Regardless of whether MyTV is running in Local Mode (SQLite) or Firebase Mode (Firestore), it tracks the following core entities:
- **Profiles**: Represents an end user. Includes `accountId` (used for Firebase integration/linking), `name`, and an `avatar` URL.
- **Shows**: The primary object. Contains TMDB metadata (ID, poster, total seasons/episodes, last or next air date), user watch state (`currentSeason`, `currentEpisode`, `status`), rating, and comments. 
- **Sources**: Represents the streaming services (e.g., Netflix, Hulu) the user has access to.
- **Recommendations**: Hand-curated or received recommendations for new shows, storing title, recommender name, and TMDB context.
- **Contacts**: Stores links to other user profiles to enable sharing or recommending.

### Local App Hosting (Household Instance)
MyTV is designed to run 24/7 on a home network as a multi-user tracker:
- **PM2 Ecosystem Configuration**: Use `ecosystem.config.cjs` to run the server as a resilient background service.
- **mDNS Auto-Discovery**: Uses `multicast-dns`/`bonjour-service` to expose the app as `mytv.local` on the network (or whatever mDNS name is choosed in `.env`).
- **Shared Profiles**: Allows quick account switching per device without complex authentication. Avatars are generated locally using initials.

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
Shows in the "Archived" or "Caught Up" state can automatically surface on the Home page if TMDB signals a newer episode is available. This is evaluated against the `lastAcknowledgedEpisode` string (e.g., `S2E5`) to prevent re-prompting.

### Library Integrity
When users search for new shows, the system always queries the user's library first, checking `tmdbId` matches to filter out duplicates before they can be added.
