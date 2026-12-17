# Flutter Parity

This document is the working parity contract for porting the web pages to
Flutter: Home, Library, Recs and Settings. The server/web version is the product reference for show-management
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

## Remaining Work

Every row below is closed. This is the work left, in the order it is planned, and it is the project's
current work order, so a new session can pick up the next item here. Not all of it is parity; remove an
item when it is done.

1. The rest of the [code review findings](backlog/code-review-2026-12.md), in the order of its
   sections. Sections 1 to 7 (security, the web offline queue, server write paths, Flutter edits,
   guards and tests, web UI consistency, and comments) are done.

Not yet scheduled: the open questions in [sharing-design.md](backlog/sharing-design.md#questions-to-settle),
and [guest connections](backlog/guest-connections.md), which needs a native app.

## Status Legend

- `matched`: Flutter behavior has been checked against the server version.
- `partial`: Flutter has the workflow, but visible details or edge cases differ.
- `mismatch`: Flutter behavior is present but wrong for parity.
- `missing`: Flutter does not yet have the workflow.
- `intentional`: Flutter differs for a documented product or platform reason.
- `deferred`: Known gap that is deliberately outside the current pass.

## Definition of Done

A page's parity is not complete until:

- Every row below is `matched`, `intentional`, or `deferred` with a reason.
- Each `intentional` or `deferred` row explains why it is acceptable.
- Shared workflows use the same Flutter component from every page that offers
  them instead of page-specific dialog variants.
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
- `src/components/RecList.tsx`, `src/components/ContactSheet.tsx` and
  `src/lib/RecsContext.tsx` for Recs
- `src/components/SourceManager.tsx` and `src/lib/sourceGraph.ts` for Sources

Primary Flutter surfaces:

- `clients/flutter/lib/src/home/watch_now_tab_content.dart`
- `clients/flutter/lib/src/home/library_tab_content.dart`
- `clients/flutter/lib/src/shows/show_dialogs.dart`
- `clients/flutter/lib/src/shows/show_payload_helper.dart`
- `clients/flutter/lib/src/shows/show_mutation_service.dart`
- `clients/flutter/lib/src/home/recs_tab_content.dart` and
  `clients/flutter/lib/src/recommendations/` for Recs
- `clients/flutter/lib/src/sources/sources_page.dart` and
  `source_helper.dart` for Sources

## Dark Mode

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Dark mode | Follows the device's light/dark setting. Each element sets its own Tailwind `dark:` colors. | intentional | Flutter also follows the device setting, but in dark mode it looks native to the device rather than like the web's dark mode: Apple's dark system colors on iPhone and Mac, Material's dark scheme elsewhere. Light mode stays matched to the web. Colors come from `MyTvPalette` roles (`lib/src/theme/mytv_palette.dart`), so a widget built from them is right in both. Windows uses the Material look for now ([backlog](backlog/misc.md#windows-dark-palette)). |

## Profiles

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Profile picture | Initials on the profile's color, drawn from its `initials` and `color` fields; empty initials take the name's. | matched | `ProfileAvatar` in `profile_avatar.dart`, held to the web's `profileAvatar.ts` by `test/fixtures/profile-avatar.json`. |
| Profile chooser | A tile per profile with its picture and name, an edit button on every tile, and Add Profile. | matched | `showProfileChooserDialog`. Flutter adds the device name to a profile made on a device, to tell same-named profiles apart, and marks a profile that is private or waiting to join the server. |
| Profile editor | One dialog for New and Edit Profile: Name, Initials (up to 2), eight colors, a live preview, and Delete when editing. | intentional | `profile_editor_dialog.dart`. Intentional difference: Flutter adds the choice between Sync with server and Local to device (a private profile), because only an installed app can keep a profile off the server; a profile on the server shows Sync with server, fixed ([backlog](backlog/profiles.md)). Saving a profile on the server works offline: the change is synced like any edit, newest edit winning per field. |
| Delete profile | Delete Profile in the editor removes any profile and its data from the server, after a confirm. | deferred | Flutter's editor deletes a profile on this device alone and removes a server profile from this device only, leaving it on the server ([architecture.md](architecture.md#local-first-sync-model)). Deleting a server profile from a device waits on the server knowing which devices use it ([backlog](backlog/profiles.md#questions-to-settle)). |

## Watch Now Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "Watch Now" title, subtitle, add button. | matched | Uses the shared Flutter `PageHeader` (in-page, italic title, square indigo add button). Every page uses it, so the app bar holds only the server banner. |
| Server/offline banner | A dark "Offline Mode" bar above every page, shown only while the server cannot be reached. Tapping it checks the server again straight away. | intentional | Offline is the installed app's normal state (it works without a server), so Flutter shows no offline bar. Instead a green dot on the profile button marks a connected server: at the top of the circle when this profile syncs with it, at the bottom when only the device is connected (the profile is only on this device, or this device kept its own copy after a reset). A bar appears only when this profile's copy was kept on the device after a reset and is not syncing; tapping it offers the reload. |
| New Releases section | Archived shows, and watching shows on a paused source, with something new by `hasNewContent` (a suspended show counts only what aired after the suspension), in the order the shows load (most recently changed first). | matched | Both clients decide the sections through a shared-rule helper (`src/lib/watchNowSections.ts`, `lib/src/shows/watch_now_sections.dart`) held to the shared fixture's cases, including future-dated episodes, announced seasons, early archives, suspended sources and Want to Watch. |
| Tabs and Caught Up | Available, Caught Up and Movies in one row, remembered, with an old or unknown value reading as Available. Available has no heading. Caught Up lists watching shows with nothing to watch under Coming, No date yet and Ended, with a sort of its own. Its cards are under _Show card actions_ in [ui-patterns](ui-patterns.md#show-card-actions), and a caught-up card has no NEW strip. | matched | The rules are in both clients, held to the fixture's `caughtUp`. The page is `WatchNow.tsx` with `WatchNowShowCard.tsx`, and `watch_now_tab_content.dart` with a widget test. |
| Available tab | Watching shows that are not archived or suspended and not caught up, most recently watched (else added) first. A caught-up show comes back by itself when something airs, however many episodes. A show with no TMDB data is listed until its user says they are caught up (the card's I'm caught up). | matched | Same helper, held to the fixture's cases and `availableNowOrder`. Flutter falls back to the row's last change for a show added on the device that has not synced its creation time yet. |
| Empty states | Uses server copy and placement for no available shows / no new releases. | matched | Available's and Caught Up's empty copy and its centered italic treatment match the server. When there are no new releases, the section is hidden, as on the web. |
| Add title action | Opens the same add/search flow semantics as the server. | matched | Opens the shared Add Title dialog; its rows are under Add Title Workflow. |
| Page filter | A filter button beside Add, tinted with a dot while on, opens the filter sheet: Recommended by pills (a name kept as text has a dashed edge), Rating pills, a Suggest to others switch, Clear and Done; choices apply as they are tapped. While on, an empty tab reads "Nothing matches your filter" with Clear Filter. Rules under _Page filter_ in [architecture](architecture.md#page-filter). | matched | `page_filter_sheet.dart`, with the rule in `page_filter.dart` held to the web's by `test/fixtures/page-filter.json`; widget tests in `page_filter_sheet_test.dart`. The same button and sheet serve Library and Recs. Flutter keeps the setting in its settings table (`PageFilterStore`). |
| Held layout | Cards keep their place for the visit, as under _Lists hold still during a visit_ in [ui-patterns](ui-patterns.md#lists-hold-still-during-a-visit), on every tab. Library does the same. | matched | `holdLayout` in both clients, held to `test/fixtures/held-layout.json`. In Flutter a pull to refresh on either page starts a visit at once, and again after the sync it runs. Widget test in `watch_now_tab_content_test.dart`. |
| Search and sort | A search box and a sort under the header, and a letter strip on a long list sorted by title, under _Search and sort_ in [ui-patterns](ui-patterns.md#search-and-sort). Watch Now's Movies tab has the search only. Library has the same. | matched | The rules are held to `test/fixtures/list-controls.json`; widget tests in `library_tab_content_test.dart`. The web's sort is the browser's own menu. |

## Watch Now Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster, title, service badge, progress text, remaining count, and card spacing match server tone. | matched | Ported from the web Tailwind classes via `MyTvColors`/`SurfaceCard`, including pinned section headers, the carrier/alias service name, and the new-release card (which, like the web, shows no service badge). Posters come from TMDB through a disk cache (`poster_image.dart`). |
| New badge | The NEW strip on a show card's poster while there is something to watch and the show's last episode aired within the last seven days; a new-release card names the new season (with a New Season pill) or counts the new episodes. | matched | Both read the air date as a local calendar date. The new-release label comes from the shared `getNewReleaseBadge` / `ShowPayloadHelper.newReleaseBadge` rule. The card's season count and remaining episodes follow the web: the stored season count, and `getRemainingCount` / `ShowPayloadHelper.remainingCount`. |
| Watched button | Marks the next episode watched, updates the row without a full-screen flash, and queues sync. Watching the last aired episode leaves nothing to watch; its card stays for the visit with the button disabled and reading Caught Up. | matched | The new position and status come from the same rule (`getWatchedProgressUpdate` / `ShowPayloadHelper.watchedProgressUpdates`), held to each fixture case's `afterWatched`, including season rollover, a future-dated next episode and a show with no TMDB data. |
| Watch Later button | A bookmark beside Watched puts the show in Want to Watch, keeping its position, with an undo. The card stays for the visit, where the same button takes it back. | matched | |
| Undo notifications | Multiple watched actions stack notifications from the top of the screen; each has its own undo and dismiss; undoing one restarts the undo window on the rest; undo reverses the change with no further message. | matched | Undo writes the pre-click progress onto the current row (`ShowMutationService.undoWatchedProgress`) so it carries the server's current progress version and is not rejected as stale once the Watched change has synced. Flutter's shared `ToastController`/`ToastStack` ports the web `ToastContext` (position, styling, 5 s undo / 3 s message, timer restart), with widget tests for order and restart. `ToastLayer` draws them above the navigator, so messages show over pages and dialogs too. All Flutter messages, including the former snackbars, use it. |
| Progress and Notes actions | The "Up Next / Last watched" line opens Update Progress, as on the Library card. The pencil beside the title opens the Notes dialog, because the Watched button leaves no room for an action row. | matched | Same Update Progress dialog as Library, and the same Notes dialog as the Library card's Notes action (see _Show card actions_ in [ui-patterns](ui-patterns.md#show-card-actions)). Widget test in `watch_now_tab_content_test.dart`. |
| Start watching | Start Watching on a new-release card sets the show watching and unarchived and records the time as last watched, which moves it to the top of Available on the next visit (until then the card stays and reads Watching, or Dismissed after Dismiss). Disabled while its source is suspended. Dismiss acknowledges the latest aired episode. Neither shows a message. | matched | |
| Movie cards | On the Movies tab. Movies in Available, Elsewhere and Coming; a card shows year and runtime, title, the Notes pencil, an availability line that opens every provider by kind (with "Your source" or "Paused" on the profile's sources, Add as source on a service to watch on that is not one, the JustWatch credit and a TMDB link), and Watched, which opens the archive dialog with its Watched on field (see _Where a movie lives_ in [architecture](architecture.md#titles-tv-and-movies)); the NEW strip while the movie became available in the last week. Delete is in the Notes dialog. | matched | Sections, lines and the NEW date come from `movie_availability.dart`, held to the web's `movieAvailability.ts` by `test/fixtures/movie-availability.json`; the view is `movie_watch_list.dart`, with a widget test. |

## Library Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "My Library" title with Manage Sources button, per-tab subtitle, add button; pinned while the list scrolls (see-through and blurred on the web, solid in Flutter, as are Watch Now's pinned headings: a blur is redrawn every frame of a scroll, and without one cards show through). The state filter is pinned with the search and sort, and hidden by a search and in share mode: All, To Watch (Want to Watch in full is too wide for a 360px phone), Watching, Suspended (only while a show is suspended or it is open) and Archive. It starts on Want to Watch and is remembered. | matched | Uses the shared `PageHeader` (new `titleAction` slot holds Manage Sources) and `LibraryState`, remembered in the settings table. The web truncates a label that does not fit; Flutter shrinks it. |
| States | Each title is in one state besides All: Archive, Want to Watch (unwatched movies included, paused source or not), Suspended, else Watching. | matched | Both clients split sections through a shared-rule helper (`src/lib/libraryGroups.ts`, `lib/src/shows/library_ordering.dart`) held to the `library` section of the shared fixture, including archived-wins-over-suspended and carrier/alias suspension. The visual treatment belongs to the Header row. Group headers (Finished Early / Completed, suspended service names) use the web's ruled label and scroll with the list, as they do on screen in the web. |
| All, Want to Watch and Watching ordering | Alphabetical order by title, case-insensitive and accent-aware. | matched | Covered by the shared fixture. Flutter folds accents to approximate the web's `localeCompare`, because Dart has no built-in collation and a plain compare puts accented titles after Z. |
| Archive list ordering | "Finished Early" by most recently watched, then by title, then "Completed" alphabetically. Completed holds `completed` shows (`isCompletedArchive`); every other archived show is Finished Early, so none is hidden. | matched | Covered by the shared fixture, including a last-watched tie and archived `watching` and `caught-up` rows. Early-archived shows do not surface "new episodes" badges, matching the server helper. |
| Suspended grouping | Groups by the carrier or alias-root name shown on the card; groups alphabetical, watching first within a group. | matched | Covered by the shared fixture, including a carrier (provided-by) and an alias source. Group names sort case-insensitively in both clients. |
| Source manager access | The Manage Sources button beside the title opens the Sources page. | matched | Opens the same Sources page as Settings; its own rows are under Sources Page. |
| Empty states | Copy and placement match server sections. | matched | Copy, icon tiles (Suspended has none, like the web) and centered italic placement are ported. |
| Page filter | The Watch Now filter button and sheet. On All, Want to Watch, Archive and any search, which hold movies too, the sheet also offers Type (Both, TV, Movies); Watching and Suspended leave it off. Whether Suspended is offered reads the whole library. Any empty state reads "Nothing matches your filter" while it is on. | matched | Filtered before the buckets in `_buildLibraryTab`, Watching and Suspended as a filter page of their own (`FilterPage.libraryShows`). |

## Library Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster, title, source/status badges, progress text, and action layout match server tone. | matched | Ported from the web `ShowCard`: edge-to-edge poster with the archived dim and rating, service and progress on one line, small status badges, one row of text actions, and the delete rail, which starts below the badges so they can run over its column. Dates use the web format in local time. The status badge comes from a shared rule (`getLibraryBadgeStatus` / `ShowPayloadHelper.libraryBadgeStatus`) held to the fixture's `libraryBadge`: an archived show reads Completed or Archived by the same `isCompletedArchive` rule that picks its archive group, never Caught Up. A watched movie shows its Movie badge and where it was watched in place of the service and progress. |
| Coming label | What is coming, on Library's cards and Caught Up's: a new season with its date, a date alone mid-season or for a special, or an announced season. None on a show archived early. Seasons use the short label. | matched | `upcoming.ts` and `upcoming.dart` have the rules, held to the fixture's `upcoming`. The same rule groups Caught Up. |
| Episode marks | Marked episodes are passed over by Up Next, and skipped ones are not remaining. Every unwatched special that has aired is remaining and new, and Up Next once no regular episode is left, oldest first; a caught-up show sets them aside until something newer airs, and watching one goes on through them. New Releases calls a new one "New special". Watching a special goes on through them, past a new episode too, until none is left or I'm Caught Up. The card of a show being watched, on Watch Now and Library, names the unwatched specials that have aired, set aside or not and leaving out one that is Up Next ("2 specials"); a tap opens Update Progress at Specials. Its "N episodes remaining" counts regular episodes, or the specials while going through them with no regular episode left, when the line is hidden. | matched | The rules are held to the fixture's marks and specials cases; see [Episode marks](architecture.md#episode-marks). Update Progress and Watched write them. What they record is held to the fixture's `watchedRecords`, and the card's count to `remaining`. |
| Progress label | "Up Next" with the next aired episode, else "Last watched" with the current position, using custom season names. | matched | Watch Now and Library cards use the same helpers, held to the fixture's `nextEpisode` and `lastWatched`. |
| Update progress action | Opens the same update-progress workflow used by Watch Now. | matched | Its rows are under Update Progress Workflow. |
| Watch Later | A text link on the card of every show being watched, caught up or on a paused source included, which makes it Want to Watch with an undo. | matched | The same action as the Watch Now bookmark. |
| Start Watching | On a Want to Watch card, disabled with a Source Paused note while its source is paused. There's More, on a show its user said they were caught up on, puts it back in Available. Unarchive makes a show Want to Watch. | matched | |
| Notes and Archive actions | Notes (with the pencil that opens Notes on the Watch Now card), then Archive Completed or Archive Early, in the card's action row. | matched | The archive link is named by the same rule archiving applies. Notes opens the same dialog as the Watch Now pencil. Both dialogs are tracked under Archive and Notes Workflow. |
| Unwatched movie | Its Movie badge and availability line (opens Where to watch) in place of the service and progress, Watched (the archive dialog) in place of Start Watching, no Archive link, and never Source Paused. The JustWatch credit is under any list with one. | matched | Widget test in `library_tab_content_test.dart`. |
| Unarchive / restore | Restores archived shows with server-equivalent status/progress semantics. | matched | Flutter routes the archived card action and queues `isArchived=false`, `status=want-to-watch`, matching server restore semantics. Neither shows a message. |
| Delete action | Confirmation and resulting sync behavior match server version. | matched | Flutter uses the web's tap-twice rail (second tap within 3 s confirms, no message afterwards), with widget tests for confirm and expiry. Both route to local delete + queued sync. |
| Share/recommend action | Card Share starts select-several share mode ("N Selected" header, cards read Select / Selected), then the Share sheet (each listed title with its TV or Movie badge, as in Bundle Ready), whose Back arrow returns to share mode with the picks kept to add more (the X cancels share mode): Friends builds a share code and ends on Bundle Ready, which lists what the code holds and has a Back arrow to the picker with every choice kept; Household sends to other members of the household, private profiles registered from devices included, picked as pills above the show list so they stay in view, as does the Select Titles count. Choosing a tab checks the server; while it cannot be reached, the tab says it needs a connection in place of its recipients, shows and Send, with Retry. The web makes Friends codes on the server, so its Friends tab does the same. | intentional | Ported as one shared sheet (`share_sheet.dart`); its Household tab checks through `recheckHousehold` (a sync attempt) and offers Retry only when trying again could help, not for a profile waiting to join. Its recipients come from the server (`GET /api/share/recipients`), because private profiles on other devices are not in this device's profile list. Flutter builds Friends codes on the device, so its Friends tab works offline. Both clients list what is in the code instead of showing it. Intentional difference: Bundle Ready also has Share Message, which opens the device's share sheet (Android, iOS, macOS, Windows; Linux keeps Copy alone), because sending through a messaging app is what phones do natively. Both clients avoid repeat sends the same way (see _Avoiding repeat sends_ in [architecture](architecture.md#sharing--import-bundles)): the Household tab marks shows the picked recipients already have and says who was skipped, and Friends has the optional Tag Friends step with its summary lines; Flutter records a tagged send on Copy or Share Message, the web on Copy. Importing codes is left for the Recs pass. |

## Recs Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "Recommendations" title, "What friends are watching" subtitle; Friend Network, Share, Import (with a red count of pending household recommendations) and Add buttons. | matched | Shared `PageHeader` with the web's Friend Network, Share, Import and Add buttons (`PageIconButton`), and the red count on Import. |
| List order | Newest first by when the recommendation was created. | matched | Flutter sorts by last change (`updatedAt`). Neither client can edit a recommendation, so that is the creation time. |
| Empty state | Users icon in an indigo circle, "No recommendations", italic hint to swap codes with friends. | matched | Copy, icon tile and placement are ported. |
| Page filter | The Watch Now filter button, first of the header buttons; the sheet offers only Type and Recommended by. While on, an empty list reads "Nothing matches your filter". | matched | |
| Friend Network | A sheet opened from the header: this profile's connection info, then "Your Friends" with Add Friend, inline rename and tap-twice delete. Add Friend suggests recommender names kept as text that are not friends yet, offers to link the shows that name a new friend as text, refuses the profile itself and a friend already added. | matched | Ported as `friend_network_sheet.dart`, with widget tests for the add rules and the suggestions. The sheet's Import button belongs to the Import code row. |
| Friend Network header | The web sheet's header also has the profile button. | intentional | Left out: switching profile under the open sheet would leave it listing the previous profile's friends. |
| Friend invite | "Generate invite msg" copies an armored invite with the profile's name and id; the id can also be copied on its own. | matched | Built on the device (`buildFriendInvite`), so it works offline. |
| Add recommendation | The Add button opens a form in the page under the header and turns solid to close it. Title with TV and movie suggestions, each with a TV or Movie badge (from three characters, 400 ms after typing stops, up to five); picking one fills in the title and keeps its media type, TMDB id and poster (full size), and editing the title afterwards drops the id and poster. A title without a picked suggestion gets a TV / Movie choice. Then the shared "Recommended by" field (see _The "Recommended by" field_ in [architecture](architecture.md#sharing--import-bundles)), optional service and notes. No message after saving. | matched | Ported as `add_recommendation_form.dart`, with widget tests for the search timing, picking a suggestion (and editing the title after) and saving. With no TMDB key there are no suggestions. |
| Share | The header Share button opens the share flow with no shows picked; the user picks them inside it from a list of the library. When any show is marked "Suggest to others", a "Suggestions only" switch beside the Select Titles label starts on and lists only those shows, plus any already picked (see _Reviews_ in [architecture](architecture.md#sharing--import-bundles)). | matched | Opens the same Share sheet as Library share mode (`share_sheet.dart`), listing every library show with none picked, as the web does. The switch is hidden when the sheet opens with shows picked, as from Library share mode, in both clients; widget tests in `share_sheet_test.dart`. |
| Import code | Import panel: paste from the clipboard or by hand. A friend invite opens Friend Network to add the friend; a backup file is refused; a recommendation code shows how many are new, sent before and duplicate, and asks before importing; a code from someone who isn't a friend yet offers to add them and opens Add Friend filled in from the code; a code changed on the way is refused, saying to have it sent again. Friend Network's Import does the same with a preview card, whose title chips carry their TV or Movie badge. The web opens codes on the server: offline, both import forms say so (with Retry) and still take a friend invite, and a code is refused rather than queued. | matched | Flutter opens and imports codes on the device (`ShareImportService`, `import_recommendation_panel.dart`), so it works offline. Both clients follow the rules under _Share codes_ and _Importing a share code_ in architecture.md, held to the same results by `test/fixtures/share-import.json`. Intentional difference: a pasted backup is pointed at Manage Data, which restores from a file. |
| Household inbox | Recommendations sent from other profiles on the server wait in the import panel with Accept / Decline: sender, date, and one row per show with its TV or Movie badge; a send of more than four lists three and "+N more", which opens the rest. A show the profile already has is dimmed with the recommendation card's badge (or "Already in Recs"). Accept imports with the share-code rules, and its message counts what it skipped. A red dot on the Recs tab marks sends that arrived since Recs was last opened. | intentional | Ported as `household_inbox_panel.dart`, with the bottom bar's dot. Intentional difference: Accept and Decline run on the server, because a send can only arrive through it; the recommendations an accept creates come down through sync. Offline, both clients still list the sends last loaded (Flutter keeps a copy per profile, `HouseholdInbox`) with the count and dot, but Accept and Decline are disabled with a note, and one sent as the connection drops is refused with a message, not queued. Widget and unit tests in `recs_tab_content_test.dart` and `household_inbox_test.dart`; the server test is in `routeEdits.test.ts`. |

## Rec Cards

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Card visual treatment | Poster (speech-bubble placeholder), title, its TV or Movie badge (beside Already in Library when shown), an indigo line with where this profile can watch it (the sources a show is on, a paused one marked, or a movie's availability line; or, for a show on none of them, where else it is; never the recommender's service, see _Where a recommendation can be watched_ in [architecture](architecture.md#where-a-recommendation-can-be-watched)) and the recommenders ("Anonymous" when there are none), quoted notes up to two lines. White card with a border and no shadow. The JustWatch credit sits under the list. | matched | Ported from the web `RecCard`. The poster comes from the recommendation's stored poster or TMDB data through `ShowPayloadHelper.posterUrl`. The line comes from `recommendationWatchLine`, whose rule (`SourceHelper.recommendationServices`) is held to the web's by `test/fixtures/recommendation-services.json`; the card's details carry providers (`TmdbService.fetchTitleDetails`). Widget test in `recs_tab_content_test.dart`. |
| Card details | Tapping a card with TMDB details opens the Where to watch view with the title's details above: year, seasons or running time and rating, the card's line, the overview, a show's networks, who recommended it with their notes in full, then every provider by kind with the profile's sources marked and Add as source, and Accept and Delete (which asks again) below them; either one done closes it. A card without details does not open. | matched | `showWhereToWatchDialog` (`where_to_watch_dialog.dart`), shared with Watch Now's movies as the web's `WhereToWatchModal` is. The elsewhere line's rule (`SourceHelper.elsewhereAvailability`) is held to the web's by the `elsewhere` cases in `recommendation-services.json`. Widget tests in `recs_tab_content_test.dart`. |
| Show details line | Year, season count and TMDB rating, read from the TMDB details stored with the recommendation. A card with a TMDB id and no stored details asks the server to fetch them once. | matched | Read from the details stored in the recommendation's data, with the server's rules. A card with none fetches them on the device (`RecommendationDetailsFiller`), which tries a failed fetch again only after a few minutes; the daily TMDB refresh keeps them current (see [architecture](architecture.md#tmdb-data-is-stored-not-looked-up)). Separators sit only between the parts shown; the web shows a leading dot when the year is missing. A recommendation typed in without picking a suggestion has no TMDB id, so it has no line. |
| Already in library | A show of the same media type with the same TMDB id, or the same title ignoring case, marks the card Already Watched (archived) or Already in Library and hides Accept. | matched | Widget test in `recs_tab_content_test.dart`. |
| Accept | One tap, unless the show is on several of the profile's sources: then "Where will you watch it?" asks which, and dismissing it accepts nothing. The server creates a watching show with the recommendation's TMDB details and poster and the service the client picked (none for a movie, or a show on none of the sources), copies the recommendation's recommenders to it and its notes into the show's notes, and deletes the recommendation. It never copies the recommendation's service or adds a source. The page stays put and an undo toast can reverse it. | matched | Flutter does the rest on the device (`RecommendationMutationService.acceptRecommendation`), waiting a few seconds for fresh TMDB details and otherwise starting from the stored ones; the TMDB refresh adds the rest later. The server also falls back to the stored details. Undo deletes the show and puts the recommendation back, with its recommenders, under a new id, because the server refuses a create for a deleted id. Tests in `recommendation_mutation_service_test.dart` follow the server route. The choice is `service_choice_dialog.dart`. |
| Delete | Tap the trash icon twice within 3 s; no message afterwards. | matched | Same tap-twice button as the web, with a widget test for confirm and expiry. |
| Edit | The web has no edit. | matched | Flutter's Edit was removed to match the web. The server's update route stays for devices that already queued edits. |

## Settings Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Header | Profile circle, "Settings" title, the profile name as subtitle, and a small white Refresh button that fetches the latest air dates for the library, disabled with a spinner while it runs. | matched | Shared `PageHeader` with `PageIconButton.outlined`, which Library's Manage Sources button also uses. Flutter refreshes from TMDB on the device, so without a TMDB key it says so instead of refreshing. A refresh counts as the day's scheduled one, as the web's does. |
| Options card | White card with an icon tile, label and indigo switch for Search for Matches and Household Sources, helper text below. Both are the profile's settings. | matched | Ported from the web classes. Intentional difference: the whole row toggles, not just the switch, because the switch alone is a small target on a phone. |
| Household Sources | The profile's choice of its own source list or the household's. Joining asks first, and says whether the profile's sources are added to a list other profiles use or start the household list. Leaving asks how, with the date the profile joined and how its old list compares with the household's: Restore my old sources (Start with no sources when the old list was empty), Copy the household sources, or Cancel; the last profile using the list is told it will be deleted. Spinner while saving, stays open on failure with a message. Needs the server. | intentional | Same dialogs and copy, the leave buttons stacked. Flutter can join or leave offline while it holds the household list, working on the device and syncing later; otherwise the switch says it needs a connection. A profile only on the device cannot use the household list, and the switch says so. |
| Local Configuration | The web has no equivalent. | intentional | Device name, server connection, TMDB key and sync controls belong to the installed app. The page follows the web's Manage Data layout (`UtilityPage` in `lib/src/theme/web_widgets.dart`). |
| Manage Sources | Opens the Sources page. | matched | The same page as Library's button; its own rows are under Sources Page. |
| Manage Data | Opens the import/export manager. | matched | Opens Flutter's Manage Data page; its own rows are under Manage Data Page. |
| Server Certificate | Shown when the server's Caddy has a certificate; opens the certificate panel. | matched | `CertificatePanelPage`, with the web's text from `shared/certificate-panel.json` (see [architecture](architecture.md#local-app-hosting-household-instance)). |
| Set Up Another Device | Shown when the server gives an HTTPS address for the Flutter build; opens a dialog with the QR code for it, the address as text, and the note about the browser's warning when there is a certificate. | matched | `DeviceSetupDialog`, with the web's text from `shared/messages.json`. Shown on a phone too, so a device already set up can set up the next. |
| About | A grey About pill at the foot of the page opens the About dialog: app icon, server name and host, name, version and build, copyright and license, the TMDB notice with a link, View on GitHub, Close. | intentional | Ported, showing the server name only while connected and the configured server's host where the web shows its own. Links open in the device's browser (`url_launcher`), with a message if none can. Intentional difference: a View licenses button under View on GitHub, because Flutter must show its bundled packages' licenses. |

## Sources Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Page shape | Full screen: white header bar with a back chevron, "Sources", the tap / edit / trash hint, and an In Use / A-Z switch. | matched | `SourcesPage` on the shared `UtilityPage`. Like the other pages over the home screen, it is rebuilt from current data while open (see [ui-patterns](ui-patterns.md#pages-over-the-home-screen-flutter)). |
| Tiles and groups | One tile per source plus each major service not added yet. In Use groups them Active, Mapped (every aliased or carried source), Suspended, Available, with counts; A-Z lists them flat. Active tiles are white with an emerald border and dot, suspended ones grey and faded, available ones show a plus. A tile shows "Same as …", "Via …" or the network. | matched | The major services are one list (`SourceHelper.majorServices`), also used by the show dialogs' service suggestions. Whether a source can be watched follows the web's `getEffectiveActive`. |
| Tile actions | Tap an available service to add it; tap a suspended source to turn it on (a carried channel off only because of its provider turns the provider on); tap an active source twice within 3 s to suspend it (an alias suspends the source it names). The trash deletes on a second tap. No messages. Suspending records the time and turning on clears it. | matched | Widget tests in `sources_page_test.dart`. Before this, Flutter's Disable left the suspended time unset, which the Library's suspended grouping and new-episode checks read. |
| Add Custom Source | The dashed button opens a form in the page: Streaming / OTA, name, optional network, and a note to link it afterwards with Edit. A name already in the list is refused with a message and the form stays open. No message after adding. | matched | Ported in `sources_page.dart`, with widget tests. |
| Edit | The pencil opens a sheet (low on phones): name, Streaming / OTA, network, and Standalone / Same as / Provided by with a picker of the other sources. Save Changes waits for a pick; an empty name is refused; a failed save keeps the sheet open with a message. | matched | `source_edit_sheet.dart`, with widget tests. Flutter keeps the source's on/off state from the current row when saving, in case it changed while the sheet was open. |

## Manage Data Page

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Page shape | Header with back chevron, "Manage Data", "Import, export, or delete your data"; an Import & Export section and a red Danger Zone. Every action runs on the server, so offline the page says it needs a connection, with Retry, in place of both sections. | intentional | Flutter keeps both sections offline, because its device backups, Merge and Clear Device Data run on the device; what needs the server is turned off with the reason. `manage_data_page.dart` on the shared `UtilityPage`, rebuilt from current data while open. |
| Export | Export Options: Profile Backup, Shows-Only Backup, Full Server Backup, Export as Recommendations; the file goes to the share sheet where there is one, else downloads. | intentional | Same choices and file names. Intentional difference: Profile and Shows-Only backups are built on the device from its own data (`backup_export.dart`), so they work offline and for a profile the server has never seen; the shared fixture `test/fixtures/backup-export.json` holds them to the server's format, which the server imports. Full Server Backup is the server's own file and needs a connection. Linux, which has no share sheet, saves to Downloads. |
| Import | Pick a file; friend invites and recommendation files are routed elsewhere; backups are checked (format, other install) and imported with Replace, Merge or as recommendations. | intentional | Flutter reads the file on the device (`backup_import.dart`): a friend invite opens Friend Network, a recommendation file is pointed at the Recs page, and a backup must pass the server's format and integrity checks. Merge & Update and Import as Recommendations run on the device by the server's rules, held to the same results by the shared fixtures `test/fixtures/backup-merge.json` and `backup-recommendations.json`; each change is queued for sync like any edit. Replace runs on the server for a profile on one (`SyncOrchestrator.replaceProfileOnServer`): the device syncs first, the server replaces the profile and raises its sync generation, and the device reloads without asking while its other devices are asked (see [architecture](architecture.md)). Offline, or while this device's copy is kept apart after a reset, Replace is shown turned off with the reason. For a profile only on the device, Replace runs there (`replaceProfileOnDevice`), held to the server's result by `expectedReplace` in `backup-merge.json`. Intentional differences: a Full Server Backup is pointed at the web app; there is no other-install warning, as on the web for a profile backup, because a profile import never changes the server's install id; on the device, the profile's name and picture are left alone, where the server's Replace restores them from a backup of the same profile; and the message afterwards counts what was added and updated. |
| Danger Zone | Delete All My Data deletes this profile's shows, sources, recommendations and friends on the server; tap twice within 3 s. | intentional | Same button and confirmation. Like Replace, it runs on the server for a profile on one (`SyncOrchestrator.deleteProfileDataOnServer`: sync first, delete, reload without asking) and on the device for a profile only there (`deleteProfileDataOnDevice`), and is shown turned off with the reason offline or while this device's copy is kept apart. Intentional difference: Clear Device Data follows it, clearing everything the app keeps on this device ([architecture.md](architecture.md#local-app-hosting-household-instance)), because a device can hold profiles that are on no server and nothing else removes them. |

## Update Progress Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Single shared dialog | Home and Library use the same update-progress workflow. | matched | Watch Now and Library open `update_progress_dialog.dart`, styled like the web's modal (low on a phone, above the navigation bar), with widget tests. |
| I'm Caught Up | Moves the position to the latest aired episode. With nothing known to have aired, it says there is nothing to watch, until another position is picked. | matched | `update_progress_dialog.dart`, with widget tests. |
| Season picker | Uses a picker populated from show metadata, with sensible fallback when metadata is absent. | intentional | Seasons in the web's order (extras first), shared with Add Title (`season_options.dart`); numeric entry without TMDB data. Intentional difference: seasons come from the stored TMDB data, which the daily refresh keeps current, so the dialog works offline; the web asks TMDB each time it opens. |
| Episode list | Lists the chosen season's episodes, with names, and dates for ones not yet aired. | intentional | Stored episodes are used; a season stored with only a count loads its episodes from TMDB as the web does, and keeps a numbered list when offline. Intentional difference: an episode that has not aired cannot be chosen as watched up to here, where the web allows it; its other choices are offered. |
| Service picker | The web's `ServicePicker`, fed by `suggestServices` (the profile's sources the show is on, or TMDB's top provider when none match): with no service chosen the field shows a single suggestion as a hint without choosing it. The list offers matching sources under Available On, then the other sources (or TMDB's pick first when nothing matches); Add or Search More offers popular services that are not sources and a custom name. Override switches to the single suggestion. | intentional | Ported as `service_picker.dart`, with widget tests; the matching rule is `SourceHelper.suggestServices`, held to the web's by `test/fixtures/service-suggestions.json`. Intentional difference: the list opens in place below the field instead of floating over the dialog, because the field sits near the foot of a scrolling dialog and a floating list would run off a phone screen. |
| Save semantics | Only the position, marks and service change, and the status follows as under _Show status_ in [architecture](architecture.md#show-status): watching something (a new position or a watched mark) starts a Want to Watch show, and an archived show keeps its status. Becoming caught up records the newest thing that has aired, and watching a special clears it. It opens at Up Next with that episode in view (a special, a newly aired season, an episode set back to Not watched), and with nothing up next at the position. | matched | `statusAfterProgress` / `ShowStatus.afterProgress`, held to `show-status.json`; the opening is `getProgressOpening` / `progressOpening`, held to the show-parity fixture's `opensAt`; widget tests. |
| Episode list and marks | The episodes of the chosen season, each with its state. A tap is watched up to here, and the dots offer Just this one, Skip and Not watched; a tap on a special's row moves it on, unwatched to watched to skipped and back. Written together on Save, with one Undo. Watched on a card marks an Up Next before the position. The unwatched specials that have aired are counted on Specials in the season list and in a line under I'm Caught Up that lists them, and Skip all above the specials skips them; Unskip all beside it puts every skipped special back to unwatched. | matched | The choices are `episode_marks.dart`, held to the web's by `test/fixtures/episode-choices.json`; the list is in `update_progress_dialog.dart`, with widget tests. The marks go in the show's queued update, as the web's go in its `PATCH` (see [Episode marks](architecture.md#episode-marks)). |
| Save sends what changed | A new service alone is not a watch, and opening at Up Next only lists it. | matched | Widget tests in `update_progress_dialog_test.dart`. |

## Archive and Notes Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Modal shape | Dialog title, fields, actions, and visual treatment follow server `ArchiveModal`. Opened for notes, it is titled "Notes & Review" with the show's title under it and saves with Save. | matched | Ported from the web modal: icon tile, italic title, star row, "Suggest to others" switch, comment box, dark Save / Archive button, close X only (no Cancel, and a tap outside does not close it), and the copy-to-clipboard share button for reviews and archived shows. Sits low on phones like the web's mobile sheet. No message after saving, as on the web. |
| Rating | Three stars with the label for the current rating beside them ("Not for me", "OK", "Liked it"). Tapping the current rating's star clears it. No rating is needed to save, in either mode. | matched | Same rules in `src/lib/showRating.ts` and `show_rating.dart`; widget tests for saving, clearing, and saving unrated. |
| Suggest to others | A yes/no switch saved with the rating, separate from it. | matched | Synced as a show field; widget test with the rating. |
| Comments | Review comments save and display like server version. | matched | Comments save from the dialog and show on archived cards as the web's one-line quote. |
| Completed vs archived early | Archiving records completed when every aired episode has been watched, returning series included, and otherwise archived (Finished Early). An archived show's badge and group read that stored status, with an archived `caught-up` show counted as Completed. | matched | `isFullyWatched` in both clients, held to the same results by the `archive` section of `test/fixtures/show-parity.json` (ended, canceled and returning shows, announced and future seasons, specials, no TMDB data). |
| Share review | Server can share/recommend review context where supported. | intentional | The review dialog's share button sends the review text in the web's wording. Intentional difference: where the device has a share sheet (Android, iOS, macOS, Windows) it opens that instead of copying; Linux copies, as the web does. |

## Add Title Workflow

| Area | Server behavior | Flutter status | Notes |
| --- | --- | --- | --- |
| Steps | Search (when "search for matches" is on), then a confirm step for the picked show; "Skip search and enter manually" and a search with no match go to Manual Entry with the title filled in. Back returns to search, or clears the form when search is off. No message after adding. Search goes through the server, so offline Add Title opens on Manual Entry with a note; the show is saved and syncs later. | intentional | Ported as `add_show_dialog.dart`, on a phone low on the screen like the web's sheet, with widget tests. Flutter searches TMDB directly, so it needs no server; when TMDB cannot be reached it says so plainly and Enter opens Manual Entry with the same note. Intentional difference: Enter takes the first result not already in the library, where the web takes TMDB's first result. Both open Enter's pick from the results already shown when they were searched for the same text, rather than searching again. |
| Search-as-type | TV and movie suggestions from three characters, 400 ms after typing stops, each with a TV or Movie badge and its year. A picked suggestion opens that title by its media type and TMDB id. | matched | |
| Confirm step | The title's poster, title, TV or Movie badge, year and description. A movie then has only "Recommended by" and notes. A show has its service; season and last episode; "I'm Caught Up", which saves the latest aired episode, or the first regular season when only specials have aired (a special never moves the position); Want to Watch, with Start Watching below it, or Add to Watching once a position or caught up starts the show; then "Recommended by" and notes. A show found on TMDB acknowledges its latest aired episode, so it does not show as new straight away. A new show starts at its first regular season. | intentional | The position saved is `addedPosition` / `ShowStatus.addedPosition`, held to `show-status.json`. Season and episode pickers are shared with Update Progress (`season_options.dart`), in the web's season order, and a season stored with only a count loads its episodes from TMDB as the web does. Intentional difference: the episode list names episodes and does not let a future episode be picked, as Flutter's Update Progress does, where the web's Add Title lists numbers only and allows them. |
| Specials | Not offered as a starting season; they are marked in Update Progress. | matched | `withoutSpecials` in `season_options.dart`. |
| Manual fallback | Title and a TV / Movie choice (TV to start), then for TV the service and season and episode numbers; "Recommended by" and notes. | matched | |
| Source selection | Adding a show picks a service only when exactly one of the profile's sources carries it, and a service not yet in Sources is added on save. | matched | Both use the matching rule and the shared `ServicePicker`. |
| Duplicate handling | Search results already in the library show a status badge (Tracking, Want to Watch, Archived, Completed), are dimmed and cannot be picked; three results show first, preferring untracked ones, with "See all". | matched | Matched by media type and TMDB id in both. An archived show's badge reads Completed or Archived by the rule that picks its Library archive group (`getTrackedStatus` / `ShowPayloadHelper.trackedStatus`). Manual entry has no TMDB id, so both point out a title of the same media type already in the library (ignoring case and surrounding spaces) but still allow the add. |

## Logic Cases To Verify

The executable baseline for the highest-risk show classifications is
`test/fixtures/show-parity.json`. Both `server/tests/showParityFixtures.test.ts`
and `clients/flutter/test/show_parity_fixtures_test.dart` read this same file.
Add a fixture before or alongside a behavior change so the web and Flutter
implementations are independently held to the same expected result. The fixture
is intentionally a compact behavior contract, not a shared implementation.

These cases should drive tests and manual comparison:

- A watched click on an active show advances by exactly one available episode
  (covered by each fixture case's `afterWatched`).
- A watched click on the final currently available episode changes the status the
  same way in both clients (covered by `afterWatched`).
- A caught-up show with a future-dated episode stays caught up until the episode
  is actually available.
- A caught-up show with an aired new episode comes back to Available by itself.
- A show with a newly announced season but no aired episodes does not leave
  caught-up solely because season metadata exists.
- Archived and completed shows appear in the same Library archive grouping
  (covered by the fixture's `library` section).
- Shows archived early do not surface "new episode" badges just because newer
  episodes exist.
- Suspended-source shows move to the same suspended section/grouping.
- A Merge & Update restore gives the same library in both clients (covered by
  `test/fixtures/backup-merge.json`, read by `server/tests/backupImport.test.ts`
  and `clients/flutter/test/backup_import_test.dart`).
- Import as Recommendations gives the same recommendations in both clients
  (covered by `test/fixtures/backup-recommendations.json`, read by the same
  two tests).
- Importing a friend's share code treats each show the same way in both
  clients: duplicate, received before or new, and what the import adds
  (covered by `test/fixtures/share-import.json`, read by
  `server/tests/shareImport.test.ts` and
  `clients/flutter/test/share_import_service_test.dart`).
- Service/source display uses the same effective source rules in both clients:
  a source's alias root, whether it can be watched now, the line under its
  tile, which sources it depends on, and the name and suspended state a show's
  service resolves to (covered by `test/fixtures/source-rules.json`, read by
  `server/tests/sourceRules.test.ts` and
  `clients/flutter/test/source_rules_test.dart`).
- A show's service is suggested from the same sources in both clients (covered
  by `test/fixtures/service-suggestions.json`, read by
  `server/tests/serviceSuggestions.test.ts` and
  `clients/flutter/test/service_suggestions_test.dart`).
- Current profile changes made on the server version appear in Flutter after
  sync, and Flutter changes appear in the server version after sync (covered
  by `npm run test:cross-client`, which runs `clients/flutter/cross_client/`
  against the real server API: joining, shows (with what Update Progress
  writes: service, marks, specials and the acknowledged episode, and when it
  was last watched), recommendations, sources with
  a profile joining and leaving the household source list, and friends).

## Implementation Notes

### Manage Data: where things are

- Export: `lib/src/backup/backup_export.dart` builds Profile and Shows-Only
  backups on the device; `SyncClient.getFullBackup` fetches the Full Server
  Backup; `lib/src/device/native_share.dart` (`shareOrSaveFile`) delivers the
  file.
- Import: `lib/src/backup/backup_import.dart`. `readImportFile` sorts the picked
  file and runs the format and integrity checks; `mergeBackupIntoProfile`
  applies the Merge rules and queues each change for sync, sources after the
  sources they link to; `importBackupAsRecommendations` applies the
  `recommendations` strategy; `replaceProfileOnDevice` is Replace for a
  device-only profile, and `SyncOrchestrator.replaceProfileOnServer` for a
  profile on the server. `_importData` in `lib/main.dart` ties them to the
  page and the file picker (`file_selector`).
- Page and dialogs: `lib/src/settings/manage_data_page.dart`. Export Options
  and Import Strategy share `_OptionsDialog` and `_OptionCard`.
- Shared fixtures: `test/fixtures/backup-export.json` (the file a device export
  must produce, which the server must import) and
  `test/fixtures/backup-merge.json` (target data plus a backup, and the result
  a merge must give, and in `expectedReplace` what a Replace must give), and
  `test/fixtures/backup-recommendations.json` (the
  same for Import as Recommendations). Their backups carry an integrity hash, so after editing
  one, recompute the hash with the server's own function, from the repo root:

  ```sh
  DB_NAME=$(mktemp -d)/rehash.db node --import tsx --input-type=module -e '
    const fs = await import("node:fs");
    const { computeIntegrityHash } = await import("./server/routes/dataIO.ts");
    const f = JSON.parse(fs.readFileSync("test/fixtures/backup-merge.json", "utf8"));
    const { integrityHash, ...rest } = f.backup;
    console.log(computeIntegrityHash(rest));
    process.exit(0);'
  ```

  In `backup-export.json` the hashed files are `expected.profile` and
  `expected.showsOnly`, and its `hashVectors` hold awkward values (Unicode,
  whole-number decimals) with their server hashes.

### Working notes for later passes

- Take colors from `MyTvPalette.of(context)` roles rather than `MyTvColors`
  shades, so the widget also works in dark mode. A role's light value is the
  web's shade; where no role has the shade a widget needs, add one rather
  than shift the light color.
- Build from the shared pieces (`SurfaceCard`, `PageHeader`,
  `PageIconButton`, `MessageBox`, `TapTwiceDeleteButton` in `lib/src/theme/`
  and `lib/src/home/`; `UtilityPage`, `UtilitySection`, `WideButton`,
  `WebDialogCard` in `lib/src/theme/web_widgets.dart`;
  `myTvInputDecoration` for text fields), and deliver in small pieces the user
  can try.
- A page pushed over the home screen opens through `_pushLivePage` in
  `lib/main.dart`, so it is rebuilt from current data while open (see
  [ui-patterns](ui-patterns.md#pages-over-the-home-screen-flutter)). Messages
  show above pushed pages through `ToastLayer`.
- An explicit `style` on a `DropdownButtonFormField`, or a `textStyle` on a
  `TextButton` / `FilledButton`, replaces the theme's font rather than merging
  with it. Start from the theme's style (`labelLarge`, `titleMedium`) and
  `copyWith`.
- A headless widget-test render at phone size is a quick way to compare
  against `docs/screenshots/` before the user runs the app. Load Roboto and
  MaterialIcons from the Flutter SDK's `material_fonts`; monospace text
  renders as boxes there, which is only the test. An animated border can look
  stale in a render taken one frame after a rebuild.
- Use the web's Tailwind shadows as `BoxShadow`s (`palette.shadowSm`,
  `myTvShadow2xl`), not Material `elevation`, which renders much heavier.
- Widget tests in dialogs and sheets should `ensureVisible` before tapping:
  a tap on something scrolled out of view misses silently and can make a
  "nothing happened" test pass. Items of a lazily built list need
  `scrollUntilVisible` first.
- A shared fixture in `test/fixtures/` read by both a server test and a
  Flutter test is how a rule is held the same in both clients. Add one with
  any rule ported from the web.
