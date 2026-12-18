# Backlog

Deferred work, known issues and future enhancements. Check here before starting something that may
already be planned, and add to it when deferring work that is not critical.

## Work order

The planned order of the next work, so a new session can pick up the next item here. Remove an item
when it is done.

Ready to build:

1. **Keep each title's details once, shared by every profile** ([shared-titles.md](shared-titles.md)).
   The server is built; Flutter's database is next, then syncing titles on their own.
2. **Refresh TMDB details by age** ([tmdb-usage.md](tmdb-usage.md)), with the last stage of the item above.
   Two values are left to confirm. Its web offline fix (the web app briefly reports the server offline on
   its first load of the day) stands alone and can go first.
3. **Make a server profile Local to device** ([profiles.md](profiles.md#questions-to-settle)). Settled
   and ready to build.
4. **Web fixes** in [misc.md](misc.md#shows-and-library): Add Title adding the first match for a
   picked suggestion, and the card left marked Already in Library after Undo of Accept.
5. **Split `lib/main.dart`** ([local-first-sync.md](local-first-sync.md)). No visible change, so it fits
   wherever it is convenient.

Waiting on a decision: [sharing-design.md](sharing-design.md),
[profiles.md](profiles.md) (household sources for private profiles, removing a profile from the
server), [tvmaze.md](tvmaze.md) and [laptop-provisioning.md](laptop-provisioning.md).

Waiting on something else: [flutter-web.md](flutter-web.md) (a measurement on an iPhone), and
[guest-connections.md](guest-connections.md) and the native Android certificate item in
[misc.md](misc.md#native-android-app-trusting-caddys-certificate) (a native app).

## Projects

Each of these has its own file because it carries a plan, a design or open questions.

| Project | Summary |
| --- | --- |
| [local-first-sync.md](local-first-sync.md) | Each installed device owns its database; the household server is an optional sync hub. Built, including the cursor design (whole joins and uploads, collisions held for the user to decide, the gap rule) and the Flutter client; splitting `main.dart` remains. |
| [tvmaze.md](tvmaze.md) | TVmaze as an early source for episodes TMDB does not list yet, and reconciling numbering between providers. |
| [profiles.md](profiles.md) | The profile editor, private profiles (on the device, taking household sends), settling which server a device has reached before anything talks to it, and a device listing only its own profiles. Open questions: household sources for private profiles, removing a profile from the server. |
| [guest-connections.md](guest-connections.md) | Visiting another household's server from a native app: sends between guest and host, and the host's household sources while there. One home server per profile; not possible from the iPhone web build. |
| [sharing-design.md](sharing-design.md) | The share records MyTV keeps (received, sent, the household inbox and recommenders) and open questions about them: showing the received and sent records, and cleaning up rows no record uses. |
| [shared-titles.md](shared-titles.md) | A `titles` table holding each show's or movie's details once, on the server and on each device, with profiles' rows keeping only what is theirs. Comes before the TMDB refresh work. |
| [tmdb-usage.md](tmdb-usage.md) | Bound how the server and clients call TMDB: fetch a title only when its details are out of date, share the answer across profiles and devices, back off when TMDB refuses, and stop a slow refresh making the web app think the server is offline. |
| [flutter-web.md](flutter-web.md) | The Flutter app's web build, the installed client on phones: the smaller gap left (first open of each screen). |
| [laptop-provisioning.md](laptop-provisioning.md) | A household with no always-on server sets up its devices from a laptop running the desktop package, which bundles Caddy for HTTPS. Open questions: what replacing the laptop means, and a device's first save. |
| [web-freshness.md](web-freshness.md) | Keep an open web page current with edits from other devices: conditional list loads (ETag), and fetch a show when its dialog opens. |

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
