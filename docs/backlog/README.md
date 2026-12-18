# Backlog

Deferred work, known issues and future enhancements. Check here before starting something that may
already be planned, and add to it when deferring work that is not critical.

## Work order

The planned order of the next work, so a new session can pick up the next item here. Remove an item
when it is done.

Ready to build:

1. **Send only what changed from the web dialogs** ([web-freshness.md](web-freshness.md#send-only-what-changed)).
   A save from a stale web page overwrites a review edited elsewhere, the only item here that loses
   data. The rest of that file follows.
2. **Make a server profile Local to device** ([profiles.md](profiles.md#questions-to-settle)). Settled
   and ready to build.
3. **Web fixes** in [misc.md](misc.md#shows-and-library): Add Title adding the first match for a
   picked suggestion, and the card left marked Already in Library after Undo of Accept.
4. **Split `lib/main.dart`** ([local-first-sync.md](local-first-sync.md)). No visible change, so it fits
   wherever it is convenient.

Waiting on a decision: [tmdb-usage.md](tmdb-usage.md) (the most visible: the web app briefly reports
the server offline on its first load of the day), [sharing-design.md](sharing-design.md),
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
| [tmdb-usage.md](tmdb-usage.md) | Bound how the server and clients call TMDB: refresh at most once a day per profile, share work across profiles, limit and back off, and stop a slow refresh making the web app think the server is offline. |
| [flutter-web.md](flutter-web.md) | The Flutter app's web build, the installed client on phones: the smaller gap left (first open of each screen). |
| [laptop-provisioning.md](laptop-provisioning.md) | A household with no always-on server sets up its devices from a laptop running the desktop package, which bundles Caddy for HTTPS. Open questions: what replacing the laptop means, and a device's first save. |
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
