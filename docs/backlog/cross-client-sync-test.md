# Cross-client sync test

A test that runs the real server against Flutter's real sync code, so a change made in one client is
shown to arrive in the other. It closes the last open case under
[Logic Cases To Verify](../flutter-parity.md#logic-cases-to-verify) in flutter-parity.md: profile
changes made on the server version appear in Flutter after sync, and Flutter changes appear in the
server version after sync.

Deferred until the user has been through the app by hand after the movie work, so that anything found
there is fixed first and the scenarios below can be adjusted to match.

## Why it is needed

Each side is already tested, but only against its own idea of the other:

- The server's route tests (`server/tests/routeEdits.test.ts`) start the real routers on a temporary
  database and check that a web edit becomes an operation a device would pull.
- Flutter's sync tests (`local_sync_service_test.dart`, `sync_client_test.dart`,
  `sync_orchestrator_test.dart`) answer every request with hand-written JSON through `MockClient`.

Nothing checks that the two agree. If the server renames a field or changes the shape of a push, pull
or snapshot reply, the Flutter tests keep passing against their stale JSON and the break shows up only
on a real device. A live test catches that drift and exercises the whole path: web edit, sync log,
Flutter pull, local SQLite row, and back.

## Decisions

- **Live, not recorded.** The alternative was to have a server test record real sync replies into a
  shared fixture that Flutter replays. It fits the existing fixture pattern but has to be regenerated
  whenever the wire format changes, which is exactly the drift it is meant to catch, so it was judged
  too much trouble to maintain.
- **CI on every push; locally on request.** The test needs both Node and Flutter and a running server,
  so it is too slow for the pre-push hook (see _Verify changes_ in [DEVELOPMENT.md](../DEVELOPMENT.md)).
  It runs in GitHub Actions on every push and from an npm script when wanted, and stays out of the
  normal `npm test` and `flutter test` runs.

## Plan

### 1. Server harness

A small Node script that starts the real routers on a temporary database and a free port, seeds a
profile, prints the base URL, and removes the database on exit. Model it on `startApp` in
`routeEdits.test.ts` rather than starting `server.ts`, which also starts mDNS, the Flutter web server
and the instance lock. TMDB stays unconfigured, so nothing calls out. Auth needs no setup:
`authMiddleware` takes the profile from the `x-profile-id` header.

The harness also needs the routes Flutter calls before it syncs (config and server identity, profiles,
sync), and a way for the test to make web-side edits: the test can call the same REST routes the web
app does (`POST /api/shows` and so on), so no browser is involved.

### 2. Flutter integration test

A Flutter test that reads the harness URL from an environment variable, saves it as the client
config, and drives the real `SyncOrchestrator`. The orchestrator already takes an `httpClient`, and
`sync_orchestrator_test.dart` shows how to set up a profile the device treats as a server profile by
writing the session settings directly, without the UI.

Two things to handle:

- **Real HTTP is blocked under `flutter_test`.** The binding answers every request with an error, and
  `sync_orchestrator_test.dart` relies on that. This test clears `HttpOverrides.global` in its setup.
- **Keep it out of the normal run.** Put it in its own directory (for example
  `clients/flutter/integration/`) or behind a tag, and have it skip when the URL is not set, so a plain
  `flutter test` neither runs nor fails on it.

### 3. Scenarios

First pass, shows and recommendations:

1. **Join.** The server profile already has shows, recommendations, sources and contacts; a fresh
   Flutter database joins it and gets the snapshot (scenario 2 in
   [sync-scenarios.md](../sync-scenarios.md)).
2. **Web to Flutter.** Through the web routes: add a show and a movie, mark watched, edit notes and
   rating, archive, delete; add, accept and delete a recommendation. After each sync the Flutter rows
   match.
3. **Flutter to web.** The same edits through Flutter's mutation services (`ShowMutationService`,
   `RecommendationMutationService`), then sync; the web routes (`GET /api/shows`,
   `GET /api/recommendations`) return the same result.
4. **Both at once.** Edits to different fields of one show on each side both survive (scenario 8b).

Second pass, once the first is stable: sources, with household sources both off and on (scenario 12),
and contacts.

Assertions compare what each client shows, not raw rows, where the two store things differently:
title, status, progress, notes, rating, archived state and media type.

### 4. Wiring

- An npm script (for example `npm run test:cross-client`) that starts the harness, runs the Flutter
  test with the URL, and stops the harness whether the test passes or not.
- A third job in `.github/workflows/test.yml` that sets up both Node and Flutter and runs that script.
- A line in DEVELOPMENT.md's _Verify changes_ section saying what the script is and when to run it.

## Open points

- **Session setup.** The likeliest snag is putting Flutter's session into the state of a device that
  has joined the server profile without going through the UI. `sync_orchestrator_test.dart` does
  enough of this to suggest it is manageable, but the join path (`bootstrapActiveProfileFromServer`)
  may need more.
- **Timing.** Keep the scenario set small enough that the CI job stays a few minutes; the second pass
  can be split into its own file if it grows.

## Size

About a day for the harness, the first pass of scenarios and the npm script, plus the CI job.
