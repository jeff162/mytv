# Cross-client sync test

A test that runs the real server against Flutter's real sync code, so a change made in one client is
shown to arrive in the other. It covers the last open case under
[Logic Cases To Verify](../flutter-parity.md#logic-cases-to-verify) in flutter-parity.md.

The first pass is built: `npm run test:cross-client` (`scripts/crossClientTest.ts`) starts the API
from `server/api.ts` on a throwaway database and runs `clients/flutter/cross_client/sync_test.dart`
against it, locally on request and in CI on every push. It covers a device joining a profile, web
edits reaching Flutter, Flutter edits reaching the web, and edits to different fields of one show on
each side, for shows and recommendations. What is left is the second pass.

## Decisions

- **Live, not recorded.** The alternative was to have a server test record real sync replies into a
  shared fixture that Flutter replays. It fits the existing fixture pattern but has to be regenerated
  whenever the wire format changes, which is exactly the drift it is meant to catch, so it was judged
  too much trouble to maintain.
- **CI on every push; locally on request.** The test needs both Node and Flutter and a running server,
  so it is too slow for the pre-push hook. It stays out of the normal `npm test` and `flutter test`
  runs.
- **Checked against what the test made, not only one client against the other.** A field the server
  drops is missing from both clients, which then still agree; comparing each with the expected result
  catches it.

## Second pass

- **Sources**, with household sources off and on (scenario 12 in
  [sync-scenarios.md](../sync-scenarios.md)). Turning them on is the account setting
  (`PUT /api/account-settings`) and the device's opt-in, so the test needs the device's opt-in set as
  the app sets it.
- **Contacts.**

Add them to `sync_test.dart` as the same kind of steps, or in a file of their own beside it if it
grows long. Each step checks both clients against the expected result.

## What it cannot catch

Every Flutter sync ends by refreshing from the server's snapshot, so a field lost from the changes a
device pulls is put back by the snapshot, on a device as in the test. A break there shows up only if
the snapshot also loses it.
