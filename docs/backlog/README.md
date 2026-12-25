# Backlog

Deferred work, known issues and future enhancements. Check here before starting something that may
already be planned, and add to it when deferring work that is not critical.

## Work order

The planned order of the next work, so a new session can pick up the next item here. Remove an item
when it is done.

Ready to build:

1. **Split `lib/main.dart`** ([local-first-sync.md](local-first-sync.md)). No visible change, so it fits
   wherever it is convenient.
2. **Tighten the rest of `architecture.md` and `shows.md`** ([architecture-review.md](architecture-review.md)). Three
   sections, each best done when working in its area.

Waiting on a decision: [sharing-design.md](sharing-design.md), [profiles.md](profiles.md)
(removing a profile from the server), [tvmaze.md](tvmaze.md) and
[laptop-provisioning.md](laptop-provisioning.md).

Waiting on something else: [flutter-web.md](flutter-web.md) (a measurement on an iPhone), and
[guest-connections.md](guest-connections.md) and the native Android certificate item in
[misc.md](misc.md#native-android-app-trusting-caddys-certificate) (a native app).

## Projects

Each of these has its own file because it carries a plan, a design or open questions.

| Project | Summary |
| --- | --- |
| [local-first-sync.md](local-first-sync.md) | Each installed device owns its database; the server is an optional sync hub. Built, including the cursor design (whole joins and uploads, collisions held for the user to decide, the gap rule) and the Flutter client; splitting `main.dart` remains, and fewer requests per sync is deferred. |
| [tvmaze.md](tvmaze.md) | TVmaze as an early source for episodes TMDB does not list yet, and reconciling numbering between providers. |
| [profiles.md](profiles.md) | The profile editor, private profiles (on the device, taking household sends, using the household source list), settling which server a device has reached before anything talks to it, and a device listing only its own profiles. Open: removing a profile from the server. |
| [guest-connections.md](guest-connections.md) | Visiting another household's server from a native app: sends between guest and host, and the host's household sources while there. One home server per profile; not possible from the iPhone web build. |
| [sharing-design.md](sharing-design.md) | The share records MyTV keeps (received, sent, the household inbox and recommenders) and open questions about them: showing the received and sent records, and cleaning up rows no record uses. |
| [flutter-web.md](flutter-web.md) | The Flutter app's web build, the installed client on phones: the smaller gap left (first open of each screen). |
| [laptop-provisioning.md](laptop-provisioning.md) | A household with no always-on server sets up its devices from a laptop running the desktop package, which bundles Caddy for HTTPS. Open questions: what replacing the laptop means, and a device's first save. |
| [web-freshness.md](web-freshness.md) | Keep an open web page current with edits from other devices: conditional list loads (ETag), and fetch a show when its dialog opens. |
| [architecture-review.md](architecture-review.md) | Make `architecture.md` easier to find things in. Sync, hosting and the rules for shows have their own files. Three long sections are left to tighten, one in `architecture.md` and two in `shows.md`, each on its own. |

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
