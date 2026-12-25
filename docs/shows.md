# Show rules

The rules for shows, movies and recommendations that the web app and the Flutter app both follow: what makes
two titles the same, what a show's status means, what is listed where, what counts as watched or new, and the
page filter. Rules both clients work out are held together by shared fixtures in `test/fixtures/`. For how
titles are stored and refreshed, see
[architecture.md](architecture.md#tmdb-data-is-stored-not-looked-up); for deliberate differences between the
clients, see [client-differences.md](client-differences.md); for UI conventions, see
[ui-patterns.md](ui-patterns.md).

## Titles: TV and movies

A show or recommendation is TV or a movie (`mediaType`, `tv` or `movie`), and so is each title in the
received and sent records and in a share code or household send. TMDB numbers movies and TV separately,
so TV 1234 and movie 1234 are unrelated: a TMDB id names a title only together with its media type.
`src/lib/titleIdentity.ts` and Flutter's `title_identity.dart` hold the rules, and
`test/fixtures/sent-summary.json` holds both to them.

- **What is the same title.** Every match compares the media type first: a TMDB match is the same media
  type and TMDB id (`isSameTmdbTitle`), and a match that also allows the title is the same media type and
  either the TMDB id or the title ignoring case and surrounding spaces (`isSameTitle`). A series and a film of one name are two
  titles. This covers search's library check, a recommendation's Already in Library badge, share-code and
  household imports, household send marks, the sent record and backup merges.
- **A profile holds a TMDB title once**, among its shows and again among its recommendations. Add Title,
  Accept and Find on TMDB check for it, but only against the copy of the profile that client holds, so two
  devices can each add one. The server takes the second copy and combines the two at once, whichever path
  brought it (`server/services/titleCopies.ts`), and at startup for copies already stored
  (`duplicateRepair.ts`).
  - The show furthest along is kept whole, since its progress, status and episode marks belong together.
    It gains the notes and recommenders of the others, and a rating, service or "suggest to others" it
    lacks. The oldest recommendation is kept, with
    the notes and recommenders of all.
  - Combining is not refusing: a refused copy would leave its device to move its own progress, notes and
    marks to a row it may not have yet.
  - Both rows as they were just before, with their episode marks and recommenders, are kept in
    `combined_copies`, because the sync log is purged and the progress of the copy removed would leave no
    trace. It is for explaining or putting right a combine by hand: no screen reads it, and it is neither
    synced nor in backups. It goes with the profile or Delete All My Data.
  - The user isn't told, because the one show left is plain to see and easy to put right.
  - Titles entered by hand without a TMDB id are left alone, since two titles can share a name (a remake, a
    foreign original). Adding one whose name is already in the library is pointed out, not blocked.
- **Missing reads as TV.** A row, sync payload, share code, household send or backup without a media type
  is TV, because one made before MyTV handled movies has none. A value that is not a media type is refused
  rather than guessed: the database checks the column, sync skips the operation, and a share code or
  backup holding one is refused whole with a message.
- **Fixed at creation.** Nothing edits a title's media type, so updates never carry it; Accept copies the
  recommendation's to the show.
- **Search finds both kinds.** Add Title and Add Recommendation search with TMDB's `/search/multi`, which
  ranks TV and movies in one list (two searches could not) and also returns people, who are dropped.
  Each result carries a TV or Movie badge and its year, so a series and its film can be told apart. A
  picked result is opened by its media type and TMDB id, never by searching its name again, which could
  open the other title of that name (the web's `GET /api/search/:mediaType/:tmdbId`). Enter takes
  TMDB's first result of either kind, and the confirm step's badge shows which it found.
- **A title typed in by hand says which it is.** Manual entry, and a recommendation saved without a
  picked suggestion, offer a TV / Movie choice starting at TV, because nothing else can tell and a
  silent default would misfile movies.
- **A title typed in by hand can be found later**, with Find on TMDB ([below](#find-on-tmdb)).
- **Movie details** come from `/movie/:id` with `release_dates` and `watch/providers` appended, one
  request. A movie stores the watch region's release dates and providers only, the providers under the
  `watch_region` and `watch_providers` keys TV details use, and no `service`, because its availability
  is worked out from all its providers rather than one picked service. `movieDetailsAsStored` in
  `server/services/tmdb.ts` and Flutter's `TmdbService` shape them, held together by
  `test/fixtures/tmdb-movie-details.json` (search results by `tmdb-search.json`). Both refreshes,
  Accept's fresh details and a recommendation card's details ask by media type.
- **A movie has no position.** Add Title offers it no service, season, episode or Caught Up, and its
  `currentSeason` and `currentEpisode` keep their defaults, which nothing reads for a movie.
- **Where a movie lives.** A movie is one item, so it has one home at each stage. Not yet watched, it is
  on Watch Now's Movies tab (the open tab is remembered per browser or device) and under Library's Want to
  Watch. Library Watching and Suspended hold shows only. Watched opens the archive dialog, which records it
  `completed` (a movie has no episodes, so `isFullyWatched` is true for one), and it is listed in the
  Library Archive with the shows; Unarchive returns it to both. Shows' Available, Caught Up
  and New Releases leave movies out.
- **A watched movie records where it was watched.** The archive dialog's Watched on field saves it as
  the movie's `service`, and the Archive card shows it, because once watched the place is a fact about
  the movie rather than a question of availability. The field starts from the one source the movie is
  included on (subscription, free or with ads) and on, when there is exactly one, and otherwise starts
  empty with the profile's sources it is on listed first (`watchedOnSuggestions`, held by the
  `watchedOn` cases of `test/fixtures/movie-availability.json`). It is also offered in the Notes dialog
  of a watched movie, starting from what was saved, but not before the movie is watched, when its
  availability is worked out instead (below), and nothing reads its `service`: an unarchived movie keeps
  the one it was watched on, so Library neither sorts it by that service nor calls it paused. Saving it
  adds no source.
- **A movie's availability is worked out, not stored.** `src/lib/movieAvailability.ts` and Flutter's
  `movie_availability.dart` read all of TMDB's providers each time (JustWatch data, the watch region's
  only), because a movie's value is answering "can I watch this now" as providers change, and
  `test/fixtures/movie-availability.json` holds both to the same results. Providers match sources as a
  show's service suggestions do (by name, or an OTA source by network). The Movies view's sections:
  - **Available**: an included, free or ad-supported provider is one of the profile's sources that is
    on. Most recently added first.
  - **Elsewhere**: released but not on a source that is on. The card's line gives the easiest way to
    watch, in order: a source of yours that is paused, free (or with ads) on any service, rent, a
    subscription service you do not have, buy, or not streaming. Free comes first because adding a free
    service costs nothing, and rent comes before a subscription because renting one movie is more likely
    than signing up for a service. Rent and buy name a store that is one of your sources first, else
    TMDB's first: a store becomes one by making it an alias of the service it belongs to ("Apple TV
    Store" as Same as "Apple TV"), and since stores only ever appear under rent and buy, that alias
    never makes a movie Available. Most recently added first.
  - **Coming**: not released. Any provider at all means released. Without one, the digital release date
    (TMDB release type 4) decides, because a movie only in cinemas cannot be watched from a source; with
    no digital date, a movie is coming while its theatrical release is ahead or within
    `COMING_AFTER_THEATRICAL_DAYS`, since it is still in cinemas, and otherwise not streaming. Soonest
    date first, undated last.

  The provider list offers **Add as source** on a service to watch on (subscription, free or with
  ads) that is not a source, which adds it as a streaming source that is on, so a movie found free on
  Pluto TV can move to Available in one tap. Stores to rent or buy from do not offer it, because they
  are not somewhere a show or movie is watched.

  TMDB's data cannot say what the user's plan covers (a paid channel on Prime, say), which the movie's
  notes are for, and it can lag reality by a few days.
- **The NEW strip on a movie** marks one that became available in the last week. Providers are
  refreshed, not logged, so each refresh records it in `shows.availableSince` (`availableSinceAfterRefresh`):
  the refresh time when the stored and new TMDB data, judged against the same current sources, go from
  not available to available; kept while it stays available; cleared when it is not. Turning a source
  on therefore marks nothing new: NEW means newly streaming. It is metadata the refresh owns, like
  `lastAiredDate`, so no edit or sync operation carries it; devices take the server's from the profile
  snapshot and work out their own when they refresh, and backups carry it.
- **JustWatch is credited wherever its data shows**, as TMDB's terms require: the movie provider list,
  the Movies view, Library while it lists an unwatched movie, the service picker's suggestions and the About text.

## Find on TMDB

A title entered by hand has no TMDB id, so it has no poster, details or episode list. Find on TMDB, on its
Library or Recs card and in a show's Update Progress, makes it the TMDB title the user picks
(`FindOnTmdbModal.tsx`, Flutter's `find_on_tmdb_dialog.dart`).

- **What changes.** The TMDB id, name, poster and details come from TMDB. Progress, status, rating, notes
  and recommenders stay. A show with no service is offered one, as in Add Title.
- **What has aired counts as seen**: the newest episode is recorded in `lastAcknowledgedEpisode`, or
  everything that aired before the match would show as new. `src/lib/titleMatch.ts` and Flutter's
  `title_match.dart` have the rule, held together by `test/fixtures/title-match.json`.
- **The media type is part of the match**, so only titles of the same type are listed.
- **A title the profile has already can't be picked**, so a copy the user can see is theirs to sort out.
  One added elsewhere that this client hasn't seen is combined with it (_Titles: TV and movies_ above). A
  recommendation is checked against the other recommendations only.
- **The position may not be one TMDB lists**, since numbers kept by hand may count the seasons another
  way. It is kept, and the dialog says to set it in Update Progress.
- **It is an ordinary edit**: it syncs, the newest edit wins, and its Undo takes back only what it
  changed.
- **A backup from before a match** still names the title without an id, so merging one pairs a row by its
  own id first and adds no second copy.

## Where a recommendation can be watched

A recommendation arrives with the recommender's service, which is where they watch it. What matters to
the person receiving it is where _they_ can watch it, so both the card and Accept work that out from
the title's providers and this profile's sources, as Add Title does
(`recommendationServices` in `src/lib/sourceGraph.ts` and Flutter's
`SourceHelper.recommendationServices`, held by `test/fixtures/recommendation-services.json`).

- **A show** is on the sources `suggestServices` matches. The recommender's service counts only when
  TMDB matched none and it is one of this profile's sources, which is how a title typed in by hand, with
  no TMDB data, can still name one.
- **A movie** has no service. Its card shows the availability line Watch Now's Movies view would
  (_Titles: TV and movies_ above).
- **The card** says which sources a show is on (a paused one is marked), or the movie's line, in place
  of the recommender's service. A show on none of them says where else it is: "Not on your sources ·
  streaming on" the first two services, "+N" for the rest; "rent or buy" when it can only be rented or
  bought; "Not streaming" when it has no providers (`elsewhereAvailability`, held by the `elsewhere`
  cases in the same fixture). No line means nothing is known yet. The list carries the JustWatch
  credit, since the line is its data.
- **Tapping a card** that has TMDB details opens them in the Where to watch view Watch Now's movies use
  (web `WhereToWatchModal`, Flutter `showWhereToWatchDialog`): year, seasons or running time and
  rating, the card's line, the overview, a show's networks, who recommended it with their notes in full,
  then every provider by kind with this profile's sources marked and Add as source on a service to
  watch on. Under the providers are Accept (unless the title is already in the library) and Delete,
  which asks again; the view stays open while Accept asks which source to watch on, and closes once
  either is done. It is read from the stored details, so opening it costs no TMDB request.
- **Accept** gives the show the one source it is on; asks "Where will you watch it?" when it is on
  several, and dismissing that accepts nothing; and leaves the service empty when it is on none, for the
  user to set later. The client sends its choice (`service` in `POST /api/recommendations/:id/accept`),
  because the pick is the user's. The server never copies the recommendation's service and never adds a
  source: a recommender's "Netflix" would otherwise add a service the user may not have.
- A refresh also takes TMDB's current title for a row with a TMDB id, since that title came from TMDB and
  is never typed, so a rename on TMDB reaches the library.

## Show status

A show's `status` is what its user has decided about it; whether they are caught up is worked out from the
position and what has aired. The rules are `src/lib/showStatus.ts` and Flutter's `show_status.dart`, held
together by `test/fixtures/show-status.json`. Want to Watch is stored because it cannot be worked out:
"added but never watched" does not describe a show put aside partway. Caught up is not stored, because a
stored copy goes stale the day an episode airs; the one exception is below. The server refuses any other
value from every entry point (the routes, sync push and backup restore), because a show whose status
is none of these is on neither Watch Now nor Library. A show added without one is watching.

- **`want-to-watch`:** interested, not following it now, perhaps partway. Where a title starts when added
  or accepted, where Watch Later and Unarchive put a show, and where an unwatched movie stays. It is never
  new, so it is in neither section of Watch Now, and it stays in Library's Want to Watch on a paused
  source.
- **`watching`:** following it, with or without an episode to watch. Adding with a position, Start
  Watching
  and any new position set it.
- **`caught-up`:** watching a show with nothing known to have aired (no TMDB data), whose user says there
  is nothing to watch. This is the one case that cannot be worked out. Once TMDB data says what has aired,
  it reads as watching.
- **`completed` and `archived`:** archived, finished or early.

**Watched wins over Watch Later** when two devices make them without seeing each other
(`server/showProgress.ts`). An episode watched is something that happened, and Watch Later is easily
chosen
again. Watch Later carries the progress version its device last saw and is refused once the progress has
moved on, and its user is told. A progress edit takes a Want to Watch show to watching, whichever clock is
later, unless it says Want to Watch itself (an undo, a restored backup). Neither loses the position.

## Watch Now and Library

Watch Now lists the shows being watched, whether or not an episode is out, and Library holds every title,
so "what am I watching?" and "where is that show?" each have one answer. The statuses are under
[Show status](#show-status); this is how the two pages list them, in both clients.

- **Watch Now has one row of tabs, Available | Caught Up | Movies**, because a second row would be one too
  many on a phone. Available is the watching shows with an aired episode left, however many have aired: a
  caught-up show comes back by itself when something airs, with the NEW badge and without Start Watching,
  because the user already follows it. Caught Up is the rest, grouped as **Coming** (next air date first),
  **No date yet** and **Ended**; an ended show offers Archive, so they do not pile up.
- **New Releases sits above Available, only for shows not being watched**: archived as completed, or on a
  paused source ([Notification System](#notification-system-new-content)). A new season of a watched show
  therefore arrives without asking first, and Watch Later is the answer for a season the user does not want
  yet.
- **Library's state filter is All | Want to Watch | Watching | Suspended | Archive**, with Suspended offered
  only while a show is suspended. It starts on Want to Watch and is remembered, which keeps the page about
  what to watch next without hiding the rest. It is pinned with the search and sort, because tabs that
  scrolled away would leave a sort on screen without the tab it belongs to.
- **Suspended is not a status.** It comes from the show's source and covers the status beneath it, so
  turning the source on puts the show back where it was. A watching show on a paused source leaves Watch
  Now, since it cannot be watched, and is listed under Suspended; a Want to Watch one stays under Want to
  Watch with a paused badge, so pausing a source does not take its shows out of the list of things to
  watch next.
- **Watch Later is on the Watch Now card and on every watching show's Library card**, or a caught-up or
  suspended show could not be put aside.
- **Update Progress changes only the position**, with a shortcut to the latest aired episode.

## Notification System (New Content)

A show surfaces as new when TMDB shows a newer episode its user has not seen. New Releases lists only
archived shows and those on a paused source; a watching show is already in Available or Caught Up
([Watch Now and Library](#watch-now-and-library)). One rule serves both pages (`hasNewContent` and
`hasUnacknowledgedContent` in `src/lib/utils.ts`), and it is meant to avoid notification fatigue:

- **A show archived early is never new.** Archiving before every aired episode was watched
  (`status === 'archived'`) says the user lost interest. Archiving with nothing left to watch records
  `completed` instead, returning series included, so that show is still told about its next season
  (`isFullyWatched`).
- **More than one new episode is quiet.** With two or more unwatched, the badge goes. So a completed show
  that gets a new season is announced once, when its first episode airs, and not again until the user starts
  watching.
- **A paused source announces only what aired since it was paused.** A user who was already behind is not
  told again because the source is off.
- **Dismissing lasts until something newer airs.** The newest episode is recorded in
  `lastAcknowledgedEpisode`, such as `S2E5`.
- **Only what has aired counts.** A season TMDB has announced with no episodes is not something to watch, and
  where the stored details have episode dates, those decide rather than the season's episode count. A
  caught-up show therefore comes back when the next episode's date arrives, and not before.

How specials count is under [Episode marks](#episode-marks).

- **An archived show is Completed or Finished Early**, from its stored status, which its badge reads too. Any
  status but `completed` is Finished Early, so no archived show is left out of both (`isCompletedArchive`).
- **The next air date in Caught Up** is worked out from TMDB's data (`getUpcoming`) and not from the stored
  `nextEpisodeReleaseDate`, because a refresh keeps that date after TMDB withdraws it.

## Episode marks

A show's position (`currentSeason`/`currentEpisode`) says every regular episode up to it was watched and
none after it was. That is right for nearly every show, and wrong for three things: episodes that stand
alone and can be watched in any order (Black Mirror), an episode the user will never watch, which would
otherwise have to be called watched for the show ever to be caught up, and specials, which TMDB lists as
season 0, have a timeline of their own, and would all count as watched because every position is past
season 0.

**The position stays, and only the exceptions are stored.** A **mark** on one episode is an exception:
`watched`, `skipped` or `unwatched`, whatever the position says, or `cleared` for none. Since almost
everything is watched in order, most shows have no marks, and a Watched click
stays the small edit it is. A row for every watched episode would make the common case pay
for the rare one.

Both clients work out what marks mean, because Flutter has to without a server; the server stores and
merges them and works nothing out. The rules are in `src/lib/episodeMarks.ts` and `src/lib/utils.ts`, and
Flutter's `episode_marks.dart` and `ShowPayloadHelper`, held together by the `marks` and specials cases of
`test/fixtures/show-parity.json` and by `test/fixtures/episode-choices.json`.

| Episode | With no mark | `watched` | `skipped` | `unwatched` |
| --- | --- | --- | --- | --- |
| Regular, up to the position | watched | watched | skipped | unwatched |
| Regular, past the position | unwatched | watched | skipped | unwatched |
| Special | unwatched | watched | skipped | unwatched |

- **A regular episode** is one in a season numbered 1 or higher, including a season TMDB has named. A
  special is in season 0.
- **Skipped is neither watched nor remaining**, and never Up Next. It is only ever the user's explicit
  choice: starting at season 3 does not say the first two were skipped.
- **`unwatched` is a mark** because undoing a skip before the position would otherwise make the episode
  watched, which is untrue. Past the position undoing a skip clears it instead, because an `unwatched` mark
  would still stand once the position moved past it.
- **Remaining** is every aired episode that is unwatched, specials included unless they are set aside (below).
  Nothing remaining is caught up.
- **Marking never moves the position**, and nothing tidies marks the position has passed. A position written
  from worked-out state would be a progress edit nobody made, competing with real ones in sync.
- **A show with no TMDB data** has no episode list, so it has no marks, and caught up stays what the user says
  ([Show status](#show-status)).

**Up Next** is the first unwatched episode that has aired, looking in this order:

1. Regular episodes after the position.
2. Regular episodes up to the position. Only an `unwatched` mark puts one here, and the user should not be
   sent back to it while still moving forward.
3. Unwatched specials, oldest first, unless they are set aside. The oldest comes first even when a newer one
   is what brought the show back, and Skip all is the answer to old extras.

Watched on an Up Next from step 1 moves the position to it, which is safe because every episode passed over
has a mark. From step 2 or 3 it marks the episode watched (`getWatchedChoice`, Flutter's `watchedChoice`),
since `getWatchedProgressUpdate` leaves the position alone there.

**Specials** (`getProgressRecord` in `utils.ts`, held by the specials cases of `show-parity.json`):

- **A special never moves the position.** Placing specials into the episode order by air date would
  make the user watch or skip each one before going on.
- **Every unwatched special that has aired is remaining**, whenever it aired. One with no air date is left
  out, since it may not have aired. Counting only the specials that aired after the show was started would draw a
  line the user cannot see.
- **A show can be caught up with unwatched specials.** Becoming caught up records the newest thing that has
  aired, special or regular, in `lastAcknowledgedEpisode`, and while it is still the newest the unwatched
  specials are set aside: not remaining and not Up Next, and named only by the card's line. It is recorded by
  watching the last regular episode (Watched, or in Update Progress), by I'm Caught Up, and by Dismiss on New
  Releases. TMDB's season 0 often holds dozens of old extras, and this is what keeps them from holding a show
  in Available.
- **Anything that airs afterwards brings them back**: an episode, a season or a special. A new regular episode
  is Up Next; otherwise the oldest unwatched special is.
- **Watching a special means the user is going through them** (`watchingSpecials`, a synced show field), so
  they are not set aside. A new episode that airs meanwhile comes first, and once it is watched Up Next goes
  back to the next special rather than the show becoming caught up with them set aside. It ends when none is
  left unwatched (the last watched or skipped, Skip all), or with I'm Caught Up; otherwise finishing a later
  season would land in old specials. Skipping one changes nothing else. It is its own field because
  `lastAcknowledgedEpisode` already means the newest thing recorded on becoming caught up, and neither can be
  worked out from the other or from the marks.

**What the other show rules make of them:**

- **`isFullyWatched`:** nothing regular remaining. Skipped episodes do not prevent Completed, for a returning
  series too. Nor does an unwatched special: one the user ignored would otherwise make the show Finished
  Early, which silences its next season as well.
- **`hasNewContent`:** the newest episode to air, regular or special, is unwatched and is not the one recorded.
  The rules against notification fatigue ([Notification System](#notification-system-new-content)) count the
  regular episodes left and only the specials that aired after the one recorded, so old extras do not silence
  a new episode. New Releases labels a new special as one, not as an episode.
- **`getProgressRecord`, `getWatchedRecord`:** what an edit, or Watched on a card, writes to the specials'
  record (`lastAcknowledgedEpisode`, `watchingSpecials`), held to the fixture's `watchedRecords`.
- **`getRemainingCount`:** what a card says remains, held to the fixture's `remaining`. It counts regular
  episodes only, so old specials appear only in the card's specials line. While the user is going through the
  specials with no regular episode left, it counts the unwatched specials instead, and the line is hidden so
  they are not counted twice. Fewest Left sorts by it.
- **`getUpcoming`** shows a dated special as Coming, and the special brings the show back to Available when it
  airs.

**Seeing unwatched specials.** Specials set aside are never Up Next and do not stop a show being caught up, so
the card says they are there; otherwise "caught up" would hide them. An unwatched special here is one that has
aired and is neither watched nor skipped, set aside or not (`getCardSpecialCount`).

- **The card names them ("3 specials")** on Watch Now and Library, for a show that is being watched, caught up
  or not. It is a quiet line and not a badge: the show's place, its group and New Releases ignore it. One that
  is Up Next is not counted again. A tap opens Update Progress at Specials.
- **Update Progress** shows the number on Specials in the season list and in a line under I'm Caught Up that
  opens that list. A Want to Watch or archived show has it there only.
- **Skip all** skips the unwatched specials that have aired, leaving out one still to air so it is seen when it
  airs. **Unskip all** puts every skipped special back to unwatched, one skipped before it aired too, and
  leaves the watched ones. Each shows only when it has something to do, and both can show at once (old extras
  skipped, a new one aired), which is why Skip all does not turn into Unskip all.
- **I'm Caught Up** leaves the specials' marks alone, and sets the unwatched ones aside.

**Update Progress choices** (_Choices_ in `episodeMarks.ts`). Each episode shows its state, and choosing one
offers Watched up to here (the default, which moves the position), Just this one (a watched mark), Skip, and
on one watched or skipped, Not watched. A special has no position to set, so a tap on its row moves it to its
next state instead: unwatched, watched, skipped, and round again. Choices are collected and written together
on Save, with one Undo, and closing discards them.

- **Watched up to here on a skipped episode** watches it. Skips it passes stay, and I'm Caught Up clears none.
- **Moving the position back clears the `watched` marks after it**, since going back says the user is watching
  those again. `skipped` marks stay. Undo restores both.
- **A watched mark starts the show** (status watching), as a new position does, except on an archived show.
  Skip and Not watched leave the status alone. A Watch Later made elsewhere without seeing the mark, and later
  than it, still wins the status, because marks leave `progressVersion` alone.
- **It opens at Up Next**, with that episode in view: a special, a newly aired season, or an episode set back
  to Not watched; with nothing up next, at the position. The card's specials line opens it at Specials.
- **Save sends only what changed**, so a change of service is not a watch, and opening at a newly aired season
  is only a view.
- **Skip is only here**, not on cards, so a skipped episode shows as Skipped only where it can be undone.
  Dismissing a special from a card takes a tap on its specials line first.
- **Add Show leaves Specials out**, because its Last Episode does not say whether the specials before it were
  watched.

**Writing a mark.** Both clients:

- **Date a new edit after the stored one** (`max(now, stored + 1)`), because the clock can step back and the
  newest edit wins.
- **Set the show's `lastWatchedAt` with a watched mark**, and not with a skip. That edit of the show also makes
  a delete of the show elsewhere a collision for the user. A skip alone does not: the delete wins.
- **Clear `unwatched` marks the position moves over.** Watched clears one on its episode, and Watched up to
  here all it covers, or the episodes would go on being unwatched. Moving the position back clears marks too,
  rather than setting them to `unwatched`.
- **Record TMDB's episode id** from the stored episodes when the mark has one, because TMDB can renumber
  episodes and the id cannot be recovered afterwards. Acting on a renumbering is in
  [tvmaze.md](backlog/tvmaze.md#renumbering).

**Season 0's dates** are fetched with a show's details, like those of the seasons around the viewer's position
(`episodeDateSeasonTargets` and Flutter's `_episodeDateSeasonTargets`). A show whose stored details lack them, as
when they were fetched for a recommendation, has no specials that count until it is refreshed.

**Storage and sync:**

- **A mark is only ever set.** Removing one sets it to `cleared`, so there is no delete to sync. The state the
  position gives would not do, because it would still stand once the position had moved. Its id is derived from the show, season and episode, so two devices marking one episode make one row.
- **Sync:** the `episode_mark` entity, with `create` as its one action, which stores the mark or replaces its
  state. The newest edit of each wins by `updatedAt`, and the server refuses an older one. It leaves
  `progressVersion` alone, so a mark and a progress edit made apart both apply.
- **They live and die with their show.** A trigger deletes them with it on the server and on each device, as
  for recommenders, so that is not synced. The server refuses a mark whose show is gone, and the device drops
  it without a message, because the show's own delete or collision says what happened.
- **A show created again takes its marks along:** adding a profile back to a server, and keeping a show deleted
  elsewhere, queue them after the show, as for recommenders. Until then the authoritative snapshot pass leaves
  the marks of a show the server lacks, which it lost with the show.
- **They go with the edit of their show.** The web sends them in the show's `PATCH` (`marks`), and Flutter in
  its queued show `update` (`marks`), each dated when the edit was made. A position the server refuses as stale
  takes its marks with it, because moving back clears marks that would otherwise be lost with the position
  where it was; a refused device takes the server's marks with its position. Flutter queues marks with no
  edit of the show (a skip) as `episode_mark` creates, so a delete of the show elsewhere simply wins, where an
  edit of the show would be a collision for the user. Until its show update is sent, a device keeps its own
  marks of that show over the server's, as for any row with a change queued.
- **A position is never in season 0.** One from an old page, device or backup becomes `watched` marks on the
  specials up to it, where it is read (`specialsWatched`). A show added starts at S1 E0; an edit moves
  nothing.
- **Backups** carry them, for a shows-only backup too. A restore points each at its show's id and drops one
  whose show it left out. In a Merge the newest edit of each mark wins, whichever copy of the show did.
- **Flutter** adds them to a show's payload as it is read (`LocalDatabase.getShows`), so every rule sees them,
  and takes them out when it is stored or sent, so the table stays their only copy. The web gets them with
  the list of shows.

## Page filter

One filter, set from a button in the page header, narrows Watch Now, the Library and Recs to what
matches. It answers questions the lists cannot: "what did Sid recommend", "what did I like", "what would
I pass on". The rule is `src/lib/pageFilter.ts` and Flutter's `page_filter.dart`, held to the same
results by `test/fixtures/page-filter.json`, so the clients cannot drift on what "Liked" or "Recommended
by Sid" means. The sheet and button are `PageFilter.tsx` and `page_filter_sheet.dart`.

- **Groups.** Type (Both, TV, Movies), Recommended by (people), Rating (Liked, OK, Not for me, Unrated)
  and Suggest to others. The criteria are independent, so choices within a group widen the list (Sid
  _or_ Alex) and groups narrow each other (Sid _and_ liked). Type is one choice rather than pills,
  because TV and Movies together would mean both, which is no filter; a title with no media type counts
  as TV.
- **Pages.** Recommendations have no rating or "Suggest to others", so Recs reads only Type and
  Recommended by. Type applies only where both kinds are listed: Recs, and Library's All, Want to Watch and
  Archive (`library`). Watch Now has its own Movies tab, and Library Watching and Suspended hold only
  shows, so they are a page of their own to the filter (`libraryShows`). A Library search covers every
  state, so it is read as `library` whichever state is open, or Type could not narrow the movies it finds. A group a
  page does not read is hidden in its sheet and ignored, but keeps its setting for the pages
  that read it, and Clear on a page clears only the groups that page reads. A rating filter on Watch Now
  usually matches little, because ratings are mostly set on archiving; that is accepted to keep one
  filter rather than one per page.
- **Recommended by** reads the recommender rows (see [Recommenders](architecture.md#recommenders)): a person is matched by friend id
  when the row has one, else by name ignoring case, so a name never added as a friend can be picked, and
  a friend and a text name that read the same are separate choices. The sheet lists only people who
  recommended something in the profile, so no choice matches nothing, and a picked person who no longer
  recommends anything (a friend deleted, a show removed) is ignored rather than leaving the filter stuck
  on someone the sheet cannot show.
- **Showing that it is on.** There is no room for active-filter chips under the header, so the button
  is tinted with a dot while the filter is on there, and an empty list says "Nothing matches your
  filter" with Clear in place of the page's empty copy. The empty state matters most: an empty page
  explained only by a small dot reads as lost data. Whether Library's Suspended is offered
  reads the whole library, so it does not vanish while the filter hides its shows.
- **Storage.** Per profile, on each device (web `localStorage`, Flutter's settings table), remembered
  across launches and not synced: it is a view preference, not data about a show, and other devices
  and household members have no use for it. The header indicator is what makes remembering it safe.
