# Flutter Home and Library Parity

This document is the working parity contract for the Flutter Home and Library
conversion. The server/web version is the product reference for show-management
behavior and interaction shape. Flutter may differ internally for local storage,
sync, platform controls, and layout constraints, but visible behavior should
match the server version unless the difference is explicitly marked here.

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
| Header | Profile circle, "Watch Now" title, subtitle, add button. | partial | Flutter has the pieces, but spacing and visual weight still need direct comparison. |
| Server/offline banner | Only appears when a server is configured; shows online/offline state above the page header. | partial | Implemented globally, but should be checked on Home, Library, Recs, and Settings. |
| New Releases section | Shows eligible archived/caught-up/watching items with newly available episodes. | partial | Flutter has a New Releases section, but eligibility must be checked against the server helper rules, including future-dated episodes. |
| Available Now section | Shows watchable active items, sorted like the server version. | partial | Recent sort work exists, but needs fixture-level comparison with the server list. |
| Empty states | Uses server copy and placement for no available shows / no new releases. | missing | Needs parity check and implementation where absent. |
| Add show action | Opens the same add/search flow semantics as the server. | partial | Search-as-type and manual behavior need a server-flow comparison. |

## Watch Now Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster, title, service badge, progress text, remaining count, and card spacing match server tone. | partial | Flutter is close structurally but not yet a deliberate visual port. |
| New badge | Newly available content displays the same badge/placement rules. | partial | Needs comparison with server card state. |
| Watched button | Marks the next episode watched, updates the row without a full-screen flash, and queues sync. | partial | Flutter behavior was improved, but needs fixture comparison for episode progression and completed/caught-up transitions. |
| Undo notifications | Multiple watched actions stack notifications; each has its own undo; restoration does not block older undo buttons. | partial | Flutter now stacks undo notifications, but the final overlay behavior needs re-checking on device-sized windows. |
| Edit/progress action | The card opens the update-progress workflow, not a raw edit-show form. | matched | Home now routes the card affordance through the same update-progress dialog used by Library. |
| Start watching | New release start action follows server semantics for transitioning archived/caught-up content back into active watching. | partial | Needs direct comparison against web behavior. |

## Library Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "Library" title, subtitle/actions consistent with web. | partial | Needs visual pass. |
| Tabs/sections | Active, Suspended, and Archive organization matches the web version. | partial | Flutter has sections, but exact membership still needs verification against the server profile. |
| Active list ordering | Alphabetical order by title. | matched | Recently corrected after user report. Keep a test so it does not regress. |
| Archive list ordering | Matches server order and grouping. | partial | Needs explicit fixture comparison. |
| Suspended grouping | Groups by suspended source like the server version. | partial | Needs comparison, including unavailable/provider relationships. |
| Source manager access | Server Library exposes source management in the Library context. | mismatch | Flutter still has source CRUD in Library plus separate Settings utility work. This needs a deliberate parity decision. |
| Empty states | Copy and placement match server sections. | missing | Needs implementation/check. |

## Library Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster, title, source/status badges, progress text, and action layout match server tone. | partial | Flutter now includes the archived rating overlay, italic title treatment, last-watched date, and review comments. Remaining work: share/delete/source-manager action parity and final spacing comparison. |
| Progress label | Shows server-equivalent "Up Next" or "Last watched" text. | partial | Flutter uses the same label shape, but user-found 3 Body Problem/Foundation mismatches still need sync and placement verification before marking matched. |
| Update progress action | Opens the same update-progress workflow used by Watch Now. | partial | Library is closer than Home, but it still lacks server-equivalent pickers. |
| Archive/review action | Uses server-equivalent archive/review modal semantics. | partial | Recent Flutter dialog exists; compare required fields, completed/caught-up handling, comments, and rating behavior. |
| Unarchive / restore | Restores archived shows with server-equivalent status/progress semantics. | partial | Needs fixture comparison. |
| Delete action | Confirmation and resulting sync behavior match server version. | partial | Needs compare; do not rely on a generic delete dialog if server has a distinct flow. |
| Share/recommend action | Server card supports sharing/recommendation affordances where applicable. | missing | Decide whether this is in the current Home/Library parity pass or explicitly defer. |

## Update Progress Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Single shared dialog | Home and Library use the same update-progress workflow. | matched | Watch Now and Library now call the shared Flutter update-progress dialog. |
| Status selector | Watching/Caught Up choices match server labels and save behavior. | partial | Flutter has a status control, but it must be checked against server semantics. |
| Season picker | Uses a picker populated from show metadata, with sensible fallback when metadata is absent. | matched | Flutter uses stored TMDB season metadata when present and falls back to numeric entry when metadata is absent. |
| Episode picker | Uses a picker based on selected season episodes and respects future availability rules. | partial | Flutter uses stored TMDB episode metadata and labels future episodes without allowing them to be selected. It does not yet fetch missing season details live the way the server modal can. |
| Service picker | Uses server-equivalent source/service picker behavior. | partial | Flutter now offers TMDB suggestions, existing sources, common services, and custom entry. The visual dropdown is simpler than the server popover. |
| Save semantics | Produces the same show payload as the server for watching, caught-up, completed, and newly released states. | partial | `ShowPayloadHelper` is the mirror point, but cases need to be server-derived. |

## Archive and Review Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Modal shape | Dialog title, fields, actions, and visual treatment follow server `ArchiveModal`. | partial | Flutter has a dedicated dialog; still needs visual comparison. |
| Rating | Required/optional behavior matches server mode. | partial | Needs direct check. |
| Comments | Review comments save and display like server version. | partial | Needs card display comparison. |
| Completed vs archived early | Server semantics decide whether the show is completed or archived early. | partial | Current behavior needs verification for caught-up shows with announced future seasons. |
| Share review | Server can share/recommend review context where supported. | missing | Decide whether to defer or port in this pass. |

## Add Show Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Search-as-type | Adding a show searches as the user types when enabled. | partial | Flutter was corrected earlier, but both Home and Recs entry points need verification. |
| Manual fallback | Manual entry exists when search is disabled or no match is chosen. | partial | Need parity check with server copy and save behavior. |
| Source selection | Adding a show uses source/service options like the server version. | partial | Needs the same ServicePicker decision as update progress. |
| Duplicate handling | Existing-show conflicts behave like the server version. | missing | Needs fixture/test. |

## Logic Cases To Verify

These cases should drive tests and manual comparison:

- A watched click on an active show advances by exactly one available episode.
- A watched click on the final currently available episode changes the status the
  same way in both clients.
- A caught-up show with a future-dated episode stays caught up until the episode
  is actually available.
- A caught-up show with an aired new episode appears in New Releases.
- A show with a newly announced season but no aired episodes does not leave
  caught-up solely because season metadata exists.
- Archived and completed shows appear in the same Library archive grouping.
- Suspended-source shows move to the same suspended section/grouping.
- Service/source display uses the same effective source rules in both clients.
- Current profile changes made on the server version appear in Flutter after
  sync, and Flutter changes appear in the server version after sync.

## Next Implementation Order

1. Add server-derived tests for update-progress save payloads, including future
   episode and caught-up/new-release cases.
2. Compare Library membership and archive grouping against one real server
   profile fixture, then fix placement mismatches.
3. Do a visual pass on Watch Now and Library cards after the workflow behavior
   is trustworthy.
