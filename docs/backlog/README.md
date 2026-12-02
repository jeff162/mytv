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
| [watched-episodes.md](watched-episodes.md) | Keep the season/episode position and add marks for the exceptions: episodes watched out of order or skipped, and specials, which count from when the user started watching. The marks, Update Progress and which specials count are built in both clients; showing unwatched specials and Skip all remain. |
| [tvmaze.md](tvmaze.md) | TVmaze as an early source for episodes TMDB does not list yet, and reconciling numbering between providers. After watched-episodes. |
| [watch-now-library.md](watch-now-library.md) | Watch Now becomes the shows being watched, under Available and Caught Up tabs, and Library holds everything with a filter for each state. Adds a Want to Watch status, and search and sort on both pages. Built; what the user has not yet tried remains. |
| [profiles.md](profiles.md) | The profile editor, private profiles (on the device, taking household sends), settling which server a device has reached before anything talks to it, and open questions: household sources for private profiles, which server profiles a device lists, first run. |
| [guest-connections.md](guest-connections.md) | Visiting another household's server from a native app: sends between guest and host, and the host's household sources while there. One home server per profile; not possible from the iPhone web build. |
| [sharing-design.md](sharing-design.md) | The share records MyTV keeps (received, sent, the household inbox and recommenders) and open questions about them: showing the received and sent records, and cleaning up rows no record uses. |
| [https-setup.md](https-setup.md) | Help a household serve the web app over HTTPS: a setup guide for Tailscale or local DNS with Caddy, and a Settings button to download Caddy's root certificate. |
| [tmdb-usage.md](tmdb-usage.md) | Bound how the server and clients call TMDB: refresh at most once a day per profile, share work across profiles, limit and back off, and stop a slow refresh making the web app think the server is offline. |
| [flutter-web.md](flutter-web.md) | The Flutter app's web build, the installed client on phones: the smaller gaps left (first open of each screen, household sources starting off). |
| [laptop-provisioning.md](laptop-provisioning.md) | A household with no always-on server sets up its devices from a laptop running the desktop package, which bundles Caddy for HTTPS. Open questions: what replacing the laptop means, and a device's first save. |
| [server-packages.md](server-packages.md) | An installable headless server for Linux and Raspberry Pi, without Electron: Node, the server, both web builds and a systemd unit in a `.deb` or tarball. |
| [cross-client-sync-test.md](cross-client-sync-test.md) | A live test that runs the real server against Flutter's sync code, so edits in each client are shown to reach the other; in CI on every push and locally on request. Waiting on a manual pass through the app. |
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
