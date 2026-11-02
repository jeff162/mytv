# Flutter Home and Library Parity

This document is the working parity contract for the Flutter Home and Library
conversion. The server/web version is the product reference for show-management
behavior and interaction shape. Flutter may differ internally for local storage,
sync, platform controls, and layout constraints, but visible behavior should
match the server version unless the difference is explicitly marked here.

The first Flutter port missed the web's look and feel, which took real effort
to get right, so these passes reset Flutter to the web as its starting point.
After that reset, either client may diverge where it makes sense for that
client (for example the native share sheet on phones); mark each such row
`intentional` with the reason.

The reason for keeping this as a matrix is practical: broad statements like
"make Home and Library match" have already allowed missed workflows. Future
passes should close rows in this file rather than relying on memory.

## Status Legend

- `matched`: Flutter behavior has been checked against the server version.
- `partial`: Flutter has the workflow, but visible details or edge cases differ.
- `mismatch`: Flutter behavior is present but wrong for parity.
- `missing`: Flutter does not yet have the workflow.
- `intentional`: Flutter differs for a documented product or platform reason.
- `deferred`: Known gap that is deliberately outside the current pass.

## Definition of Done

Home and Library parity is not complete until:

- Every row below is `matched`, `intentional`, or `deferred` with a reason.
- Each `intentional` or `deferred` row explains why it is acceptable.
- Shared workflows use the same Flutter component from Home and Library instead
  of page-specific dialog variants.
- Show-management logic is verified from server/web behavior cases, not from the
  current Flutter implementation.
- The current profile shows the same active, caught-up, suspended, and archived
  placement in both clients after sync.

## Reference Surface

Primary server/web references:

- `src/components/WatchNow.tsx`
- `src/components/ShowList.tsx`
- `src/components/UpdateProgressModal.tsx`
- `src/components/ArchiveModal.tsx`
- `src/components/ServicePicker.tsx`
- `src/lib/utils.ts`
- `src/lib/LibraryContext.tsx`

Primary Flutter surfaces:

- `clients/flutter/lib/src/home/watch_now_tab_content.dart`
- `clients/flutter/lib/src/home/library_tab_content.dart`
- `clients/flutter/lib/src/shows/show_dialogs.dart`
- `clients/flutter/lib/src/shows/show_payload_helper.dart`
- `clients/flutter/lib/src/shows/show_mutation_service.dart`

## Watch Now Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "Watch Now" title, subtitle, add button. | matched | Uses the shared Flutter `PageHeader` (in-page, italic title, square indigo add button). Recs and Settings still use the app bar until their own passes. |
| Server/offline banner | Only appears when a server is configured; shows online/offline state above the page header. | partial | Implemented globally, but should be checked on Home, Library, Recs, and Settings. |
| New Releases section | Shows eligible archived/caught-up/watching items with newly available episodes. | partial | Flutter has a New Releases section, but eligibility must be checked against the server helper rules, including future-dated episodes. |
| Available Now section | Shows watchable active items, sorted like the server version. | partial | Recent sort work exists, but needs fixture-level comparison with the server list. |
| Empty states | Uses server copy and placement for no available shows / no new releases. | matched | Available Now empty copy and its centered italic treatment match the server. When there are no new releases, the section is hidden, as on the web. |
| Add show action | Opens the same add/search flow semantics as the server. | partial | Search-as-type and manual behavior need a server-flow comparison. |

## Watch Now Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster, title, service badge, progress text, remaining count, and card spacing match server tone. | matched | Ported from the web Tailwind classes via `MyTvColors`/`SurfaceCard`, including pinned section headers, the carrier/alias service name, and the new-release card (which, like the web, shows no service badge). Posters come from TMDB through a disk cache (`poster_image.dart`). |
| New badge | Newly available content displays the same badge/placement rules. | partial | Needs comparison with server card state. |
| Watched button | Marks the next episode watched, updates the row without a full-screen flash, and queues sync. | partial | Flutter behavior was improved, but needs fixture comparison for episode progression and completed/caught-up transitions. |
| Undo notifications | Multiple watched actions stack notifications from the top of the screen; each has its own undo and dismiss; undoing one restarts the undo window on the rest; undo reverses the change with no further message. | matched | Undo writes the pre-click progress onto the current row (`ShowMutationService.undoWatchedProgress`) so it carries the server's current progress version and is not rejected as stale once the Watched change has synced. Flutter's shared `ToastController`/`ToastStack` ports the web `ToastContext` (position, styling, 5 s undo / 3 s message, timer restart), with widget tests for order and restart. All Flutter messages, including the former snackbars, use it. |
| Edit/progress action | The card opens the update-progress workflow, not a raw edit-show form. | matched | Home now routes the card affordance through the same update-progress dialog used by Library. |
| Start watching | New release start action follows server semantics for transitioning archived/caught-up content back into active watching. | partial | Needs direct comparison against web behavior. |

## Library Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "My Library" title with Manage Sources button, per-tab subtitle, add button; pinned while the list scrolls. Segmented Active / Suspended / Archive control below it, with Suspended hidden while no show is suspended. | matched | Uses the shared `PageHeader` (new `titleAction` slot holds Manage Sources) and a ported segmented control, including the emerald new-episode tint, count badge, and solid emerald new-only filter. |
| Tabs/sections | Active, Suspended, and Archive organization matches the web version. | matched | Both clients split sections through a shared-rule helper (`src/lib/libraryGroups.ts`, `lib/src/shows/library_ordering.dart`) held to the `library` section of the shared fixture, including archived-wins-over-suspended and carrier/alias suspension. The visual tab treatment belongs to the Header row. Group headers (Finished Early / Completed, suspended service names) use the web's ruled label and scroll with the list, as they do on screen in the web. |
| Active list ordering | Alphabetical order by title, case-insensitive and accent-aware. | matched | Covered by the shared fixture. Flutter folds accents to approximate the web's `localeCompare`, because Dart has no built-in collation and a plain compare puts accented titles after Z. |
| Archive list ordering | "Finished Early" by most recently watched, then "Completed" alphabetically. | matched | Covered by the shared fixture. Early-archived shows do not surface "new episodes" badges, matching the server helper. Ties in last-watched time have no defined order in either client, and an archived row whose status is neither `archived` nor `completed` appears in neither group (see TODO). |
| Suspended grouping | Groups by the carrier or alias-root name shown on the card; groups alphabetical, watching first within a group. | matched | Covered by the shared fixture, including a carrier (provided-by) and an alias source. Group names sort case-insensitively in both clients. |
| Source manager access | Server Library exposes source management in the Library context. | partial | Flutter now opens source CRUD from a Library utility control instead of rendering sources inline. The modal still needs visual comparison with the server source manager. |
| Empty states | Copy and placement match server sections. | matched | Copy, icon tiles (Active and Archive; Suspended has none, like the web) and centered italic placement are ported. |

## Library Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster, title, source/status badges, progress text, and action layout match server tone. | matched | Ported from the web `ShowCard`: edge-to-edge poster with the archived dim and rating, service and progress on one line, small status badges, one row of text actions, and the delete rail. Dates use the web format in local time. The status badge comes from a shared rule (`getLibraryBadgeStatus` / `ShowPayloadHelper.libraryBadgeStatus`) held to the fixture's `libraryBadge`: archived shows read Completed when fully watched and Archived otherwise, never Caught Up. |
| Progress label | Shows server-equivalent "Up Next" or "Last watched" text. | partial | Flutter uses the same label shape; Jamie profile sync data now matches the server for 3 Body Problem/Foundation. Remaining risk is render-helper parity, not row divergence. |
| Update progress action | Opens the same update-progress workflow used by Watch Now. | partial | Library is closer than Home, but it still lacks server-equivalent pickers. |
| Archive/review action | Uses server-equivalent archive/review modal semantics. | partial | Flutter matches the server rule that caught-up returning shows archive early rather than becoming completed. The dialog itself is tracked under Archive and Review Workflow. |
| Unarchive / restore | Restores archived shows with server-equivalent status/progress semantics. | matched | Flutter routes the archived card action and queues `isArchived=false`, `status=watching`, matching server restore semantics. |
| Delete action | Confirmation and resulting sync behavior match server version. | matched | Flutter uses the web's tap-twice rail (second tap within 3 s confirms, no message afterwards), with widget tests for confirm and expiry. Both route to local delete + queued sync. |
| Share/recommend action | Card Share starts select-several share mode ("N Selected" header, cards read Select / Selected), then the Share sheet: Friends builds an encrypted code and ends on Bundle Ready, which lists the code's readable contents; Household sends to other profiles on the server. | intentional | Ported as one shared sheet (`share_sheet.dart`). Flutter builds Friends codes on the device, so they work offline. Both clients list what is in the code instead of showing it. Intentional difference: Bundle Ready also has Share Message, which opens the device's share sheet (Android, iOS, macOS, Windows; Linux keeps Copy alone), because sending through a messaging app is what phones do natively. The web's optional Tag Friends step is `deferred` until [sent history](backlog/sent-history.md) is designed. Importing codes is left for the Recs pass. |

## Update Progress Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Single shared dialog | Home and Library use the same update-progress workflow. | matched | Watch Now and Library now call the shared Flutter update-progress dialog. |
| Status selector | Watching/Caught Up choices match server labels and save behavior. | partial | Flutter has a status control, but it must be checked against server semantics. |
| Season picker | Uses a picker populated from show metadata, with sensible fallback when metadata is absent. | matched | Flutter uses stored TMDB season metadata when present and falls back to numeric entry when metadata is absent. |
| Episode picker | Uses a picker based on selected season episodes and respects future availability rules. | partial | Flutter uses stored TMDB episode metadata and labels future episodes without allowing them to be selected. It does not yet fetch missing season details live the way the server modal can. |
| Service picker | Uses server-equivalent source/service picker behavior. | partial | Flutter now offers TMDB suggestions, existing sources, common services, and custom entry. The visual dropdown is simpler than the server popover. |
| Save semantics | Produces the same show payload as the server for watching, caught-up, completed, and newly released states. | partial | `ShowPayloadHelper` is the mirror point, but cases need to be server-derived. Covered so far: caught-up shows with a newly aired season open at the new season like the server modal; same-season new releases can be marked caught up; future-dated episode rows do not pull caught-up shows into watching; missing-metadata manual season/episode saves keep manual progress. |

## Archive and Review Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Modal shape | Dialog title, fields, actions, and visual treatment follow server `ArchiveModal`. | matched | Ported from the web modal: icon tile, italic title, star row, comment box, dark Save / Archive button, close X only (no Cancel, and a tap outside does not close it), and the copy-to-clipboard share button for reviews and archived shows. Sits low on phones like the web's mobile sheet. No message after saving, as on the web. |
| Rating | Required/optional behavior matches server mode. | matched | Required to save a review, optional when archiving, with a widget test for review mode. |
| Comments | Review comments save and display like server version. | matched | Comments save from the dialog and show on archived cards as the web's one-line quote. |
| Completed vs archived early | Server semantics decide whether the show is completed or archived early. | partial | Covered for one-season completed shows and caught-up returning shows with announced future seasons. More fixture coverage is still useful for ended multi-season shows. |
| Share review | Server can share/recommend review context where supported. | intentional | The review dialog's share button sends the review text in the web's wording. Intentional difference: where the device has a share sheet (Android, iOS, macOS, Windows) it opens that instead of copying; Linux copies, as the web does. |

## Add Show Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Search-as-type | Adding a show searches as the user types when enabled. | partial | Flutter was corrected earlier, but both Home and Recs entry points need verification. |
| Manual fallback | Manual entry exists when search is disabled or no match is chosen. | partial | Need parity check with server copy and save behavior. |
| Source selection | Adding a show uses source/service options like the server version. | partial | Needs the same ServicePicker decision as update progress. |
| Duplicate handling | Search results already in the library show a status badge (Tracking, Caught Up, Archived, Completed), are dimmed and cannot be picked; three results show first, preferring untracked ones, with "See all". | partial | Flutter matches by TMDB id like the web, with a widget test. Manual entry (no TMDB match) does not check for duplicates in either client. |

## Logic Cases To Verify

The executable baseline for the highest-risk show classifications is
`test/fixtures/show-parity.json`. Both `server/tests/showParityFixtures.test.ts`
and `clients/flutter/test/show_parity_fixtures_test.dart` read this same file.
Add a fixture before or alongside a behavior change so the web and Flutter
implementations are independently held to the same expected result. The fixture
is intentionally a compact behavior contract, not a shared implementation.

These cases should drive tests and manual comparison:

- A watched click on an active show advances by exactly one available episode.
- A watched click on the final currently available episode changes the status the
  same way in both clients.
- A caught-up show with a future-dated episode stays caught up until the episode
  is actually available.
- A caught-up show with an aired new episode appears in New Releases.
- A show with a newly announced season but no aired episodes does not leave
  caught-up solely because season metadata exists.
- Archived and completed shows appear in the same Library archive grouping
  (covered by the fixture's `library` section).
- Shows archived early do not surface "new episode" badges just because newer
  episodes exist.
- Suspended-source shows move to the same suspended section/grouping.
- Service/source display uses the same effective source rules in both clients.
- Current profile changes made on the server version appear in Flutter after
  sync, and Flutter changes appear in the server version after sync.

## Next Implementation Order

1. Continue adding server-derived tests for update-progress save payloads where
   new edge cases appear. Newly aired season, same-season new release,
   future-dated episode, and missing-metadata manual fallback cases are covered.
2. External share and the native share sheet: done. Importing codes and
   sending friend invites wait for the Recs pass
   ([backlog](backlog/misc.md#flutter-share-import-codes-and-friend-invites)).
3. Recs and Settings visual passes follow the Watch Now and Library approach:
   build from the shared pieces (`MyTvColors`, `SurfaceCard`, `PageHeader`,
   `PageAddButton` in `lib/src/theme/` and `lib/src/home/`), drop the app bar
   row for the tab in `main.dart` (`usesPageHeader`), and deliver in small
   pieces the user can try. A headless widget-test render at phone size with
   real fonts (Roboto from the Flutter SDK's `material_fonts`) is a quick way
   to compare against `docs/screenshots/` before the user runs the app.
