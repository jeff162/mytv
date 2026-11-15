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
| [local-first-sync.md](local-first-sync.md) | Each installed device owns its database; the household server is an optional sync hub. Mostly built, including the cursor design (whole joins and uploads, collisions held for the user to decide, the gap rule); splitting `main.dart` and watched/unwatched episode operations remain. |
| [watched-episodes.md](watched-episodes.md) | Replace the season/episode position with a set of watched episodes, add TVmaze as an early source for new episodes, and reconcile numbering between providers. |
| [profiles.md](profiles.md) | The profile editor, private profiles (on the device, taking household sends), settling which server a device has reached before anything talks to it, and open questions: household sources for private profiles, which server profiles a device lists, first run. |
| [guest-connections.md](guest-connections.md) | Visiting another household's server from a native app: sends between guest and host, and the host's household sources while there. One home server per profile; not possible from the iPhone web build. |
| [sharing-design.md](sharing-design.md) | Who recommended a show, what you thought of it, and what you sent or received: a 3-point rating, "Suggest to others", notes and a synced recommender list set from Add Show, Add Recommendation, the Notes dialog (today's review dialog) and Accept, plus the server's share tables; also aligns the Watch Now and Library card actions. |
| [page-filter.md](page-filter.md) | One filter from the page header for Watch Now, Library and Recs: recommended by, rating, "Suggest to others" and, with movies, type; remembered per device. |
| [movies.md](movies.md) | Track movies: a media type on shows and recommendations, TV and movie search together, a Shows / Movies selector on Watch Now, and where a movie can be watched. |
| [https-setup.md](https-setup.md) | Help a household serve the web app over HTTPS: a setup guide for Tailscale or local DNS with Caddy, and a Settings button to download Caddy's root certificate. |
| [tmdb-usage.md](tmdb-usage.md) | Bound how the server and clients call TMDB: refresh at most once a day per profile, share work across profiles, limit and back off, and stop a slow refresh making the web app think the server is offline. |
| [flutter-web.md](flutter-web.md) | The Flutter app's web build, the installed client on iPhone: the smaller gaps left (first open of each screen, household sources starting off). |
| [laptop-provisioning.md](laptop-provisioning.md) | A household with no always-on server sets up its devices from a laptop running the desktop package, which bundles Caddy for HTTPS. Open questions: what replacing the laptop means, and a device's first save. |
| [third-party-notices.md](third-party-notices.md) | Ship the license text of the third-party code in each package, and MyTV's own `LICENSE`: notices from the React bundle (luma's Vite plugin) and the server's `node_modules`, beside the program as well as inside it. |
| [server-packages.md](server-packages.md) | An installable headless server for Linux and Raspberry Pi, without Electron: Node, the server, both web builds and a systemd unit in a `.deb` or tarball. |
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
