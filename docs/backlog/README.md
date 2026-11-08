# Backlog

Deferred work, known issues and future enhancements. Check here before starting something that may
already be planned, and add to it when deferring work that is not critical.

The order the next items will be worked in is kept in
[flutter-parity.md → Remaining Work](../flutter-parity.md#remaining-work), which includes non-parity
items.

## Projects

Each of these has its own file because it carries a plan, a design or open questions.

| Project | Summary |
| --- | --- |
| [local-first-sync.md](local-first-sync.md) | Each installed device owns its database; the household server is an optional sync hub. Mostly built, including the cursor design (whole joins and uploads, collisions held for the user to decide, the gap rule); the sync docs pass, splitting `main.dart`, and watched/unwatched episode operations remain. |
| [watched-episodes.md](watched-episodes.md) | Replace the season/episode position with a set of watched episodes, add TVmaze as an early source for new episodes, and reconcile numbering between providers. |
| [share-records.md](share-records.md) | Decide what the server's share tables (received, recommender links, household inbox) are for, then show, sync or drop each. |
| [sent-history.md](sent-history.md) | Avoid sending a share that holds nothing new: Household marks and skips shows a recipient already has; Friends records tagged sends (synced) and warns when a code is all repeats. Designed, not built. |
| [https-setup.md](https-setup.md) | Help a household serve the web app over HTTPS: a setup guide for Tailscale or local DNS with Caddy, and a Settings button to download Caddy's root certificate. |
| [tmdb-usage.md](tmdb-usage.md) | Bound how the server and clients call TMDB: refresh at most once a day per profile, share work across profiles, limit and back off, and stop a slow refresh making the web app think the server is offline. |
| [flutter-web.md](flutter-web.md) | The Flutter app's web build, the installed client on iPhone: serve it from the household server, and confirm storage and behavior on devices. |
| [web-freshness.md](web-freshness.md) | Keep an open web page current with edits from other devices: conditional list loads (ETag), fetch a show when its dialog opens, and send only the fields a dialog changed, since today a stale review save overwrites text edited elsewhere. |

## Smaller items

[misc.md](misc.md) holds items too small for their own file, grouped by area: sync and profiles,
sources, Flutter parity and polish, shows and library, and server, web client and tooling.

## Adding and removing items

- **Where an item goes.** A short item goes in `misc.md` under the matching area. Give it its own file
  once it has a plan, a design or open questions worth writing down, and add it to the table above.
- **Record the reason.** Say why the work is deferred or what would trigger it, so a later reader can
  tell whether it still applies.
- **Remove finished work.** Delete the item or file when it is done, and move anything still true about
  how the system works into `architecture.md` or the matching doc. Git keeps the history.
