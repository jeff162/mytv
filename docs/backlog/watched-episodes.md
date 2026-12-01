# Watched, skipped and special episodes

A show's position (`currentSeason`/`currentEpisode`) says everything up to it was watched and nothing after
it was. That is right for nearly every show, and wrong for three things:

- **Any order.** Episodes of some shows stand alone (Black Mirror), and nothing is wrong with watching them
  in any order.
- **Skipping.** An episode the user will never watch has to be called watched, or the show is never caught
  up.
- **Specials.** They have a timeline of their own, and may or may not be watched in step with the seasons.
  TMDB lists them as season 0, which every position is past, so a new one counts as watched when it airs.

The design is settled. The marks themselves are built (step 1 of the [order of work](#order-of-work)), and how
they are stored and synced is under _Episode marks_ in
[architecture.md](../architecture.md#episode-marks). The web writes them, and Flutter does not yet (step 2).

Finding episodes TMDB does not list yet is separate: [tvmaze.md](tvmaze.md).

## The model

**The position stays, and only the exceptions are stored.** Since almost everything is watched in order, most
shows have no exceptions, existing positions need no conversion, and a Watched click stays the small edit it
is. A row for every watched episode would make the common case pay for the rare one.

An exception is a **mark** on one episode: `watched`, `skipped` or `unwatched`. A fourth state, `cleared`, is no
mark, stored so that removing one needs no delete to sync.

| Episode | With no mark | `watched` | `skipped` | `unwatched` |
| --- | --- | --- | --- | --- |
| Regular, up to the position | watched | watched | skipped | unwatched |
| Regular, past the position | unwatched | watched | skipped | unwatched |
| Special | unwatched | watched | skipped | unwatched |

- **A regular episode** is one in a season numbered 1 or higher, including a season TMDB has named. A
  special is in season 0.
- **Skipped is neither watched nor remaining.** It is never Up Next. It is only ever the user's explicit
  choice: starting at season 3 does not say the first two were skipped.
- **`unwatched` is a mark** because undoing a skip before the position would otherwise make the episode
  watched, which is untrue. Past the position undoing a skip clears it instead: an `unwatched` mark would still
  stand once the position moved past it.
- **Remaining** is every aired episode that is unwatched, specials included if they
  [count](#specials). Nothing remaining is caught up.
- **Marking never moves the position**, and nothing tidies marks the position has passed. A position written
  from worked-out state would be a progress edit nobody made, competing with real ones in sync.
- **Shows with no TMDB data** have no episode list, so they have no marks, and caught up stays what the user
  says (_Show status_ in [architecture.md](../architecture.md#show-status)).

### Up Next

The first unwatched episode that has aired, looking in this order:

1. Regular episodes after the position.
2. Regular episodes up to the position. Only an `unwatched` mark puts one here, and the user should not be
   sent back to it while still moving forward.
3. Specials that count, oldest first.

Watched on an Up Next from step 1 moves the position to it, which is safe because every episode passed over
has a mark. From step 2 or 3 it marks the episode watched. Each has its undo. While regular episodes remain,
a special shows beside Up Next as "+1 special".

### Specials

- **A special never moves the position.** Placing it into the episode order by air date was considered, and
  would make the user watch or skip it before going on.
- **One counts if it aired on or after the local day the user started watching** (`startedAt`). TMDB's
  season 0 also holds recaps, clips and extras, often dozens, and counting old ones would bring most caught-up
  shows back. New extras do count, and Skip is the answer to them.
- One with no air date, or on a show never started, does not count.
- Any special can be marked in Update Progress, whether or not it counts.

### startedAt

When the user started watching, in epoch milliseconds, stored on the show and synced.

- Set the first time a show becomes Watching, however that happens: added with a position or as watching,
  Start Watching, Watched or Update Progress. One shared rule sets it, so no path can miss it.
- It does not change afterwards. Watch Later, archiving and starting again all keep it.
- Where two devices disagree, the earlier wins, because both are claims about a first time.
- A show already started when this ships gets the migration's time, so no old special appears. Started means
  anything but Want to Watch, or a Want to Watch show with a position or a last-watched date. Movies have none.
- A backup from before this is treated as the migration treats rows.

## What the rules become

Both clients work these out, because Flutter has to without a server, and the shared fixtures
(`test/fixtures/show-parity.json`) hold them to the same result. The server stores and merges, and works
nothing out.

- **`getWatchProgress`, `isCaughtUp`, `getNextWatchableEpisode`, `getWatchedProgressUpdate`:** as above.
- **`isFullyWatched`:** nothing regular remaining. Skipped episodes do not prevent Completed, for a returning
  series too. Nor does an unwatched special: one the user ignored would otherwise make the show Finished
  Early, which silences its next season as well.
- **`hasNewContent`:** the newest episode to air, regular or a special that counts, is unwatched. The rules
  against notification fatigue go on applying (_Notification System_ in
  [architecture.md](../architecture.md#notification-system-new-content)), and Finished Early stays silent.
- **`getUpcoming`** does not change. It already shows a dated special as Coming, and the special now brings
  the show back to Available when it airs, where today the date just disappears.

## Update Progress

The episode list shows each episode's state, and choosing one offers:

- **Watched up to here**, the default: moves the position. Not offered on a special.
- **Just this one:** marks it watched.
- **Skip**, and on one watched or skipped, **Not watched**.

Choices are collected and written together on Save, with one Undo, and closing discards them. What each does is
under _Choices_ in `src/lib/episodeMarks.ts`, and `test/fixtures/episode-choices.json` holds its cases. Where the
design left a choice open:

- **Watched up to here on a skipped episode** watches it. Skips it passes stay, and I'm Caught Up clears none.
- **A watched mark starts the show** (status watching), as a new position does, except on an archived show.
  Skip and Not watched leave the status alone. A Watch Later made elsewhere without seeing the mark, and
  later than it, still wins the status, because marks leave `progressVersion` alone.
- **Save sends only what changed**, so a change of service is not a watch, and opening at a newly aired season
  is only a view.

A skipped episode shows as Skipped here, where it can be undone, and nowhere else. "+1 special" opens Update
Progress at the specials. The Watched button on a card works as it does now.

Skip is only here, not on cards, so dismissing a special takes a tap on "+1 special" first. If that proves too
much, a Skip on the card only while a special is Up Next is the place to add it.

Moving the position back clears the `watched` marks after it, since going back says the user is watching
those again. `skipped` marks stay. Undo restores both.

### Season 0 positions

- Flutter's Update Progress and Add Show save season 0 as season 1 (`_season < 1 ? 1 : _season` and the same
  in `add_show_dialog.dart`), so picking Specials E3 records S1 E3. In Update Progress choosing a special
  becomes a mark, and Add Show leaves Specials out, because its Last Episode does not say whether the specials
  before it were watched. The web does both.
- Positions already in season 0 are converted, and so are any that still arrive: see _Episode marks_ in
  [architecture.md](../architecture.md#episode-marks).

## Writing a mark

The web does all of this, and Flutter has to as well:

- **Date a new edit after the stored one** (`max(now, stored + 1)`), because the clock can step back and the
  newest edit wins.
- **Set the show's `lastWatchedAt` with a watched mark**, and not with a skip. That edit of the show also
  makes a delete of the show elsewhere a collision for the user. A skip alone does not: the delete wins.
- **Clear `unwatched` marks the position moves over.** Watched clears one on its episode, and "Watched up to
  here" all it covers, or the episodes would go on being unwatched. Moving the position back clears marks too,
  rather than setting them to `unwatched`.
- **Refuse marks with the position they came with.** Moving back clears marks, and if the server refuses the
  move they must not be cleared without it. The web sends both in one request. Flutter queues marks as their
  own operations, so its show update has to carry them instead, and a device refused has to take the server's
  marks with its position.
- **Make Watched on an earlier Up Next write a mark.** `getWatchedProgressUpdate` already leaves the position
  alone there, so until then it would change nothing.

### Episode dates

Season 0's dates are not fetched: `episodeDateSeasonTargets`, and Flutter's
`_episodeDateSeasonTargets`, take only seasons above 0. A show that has a season 0 needs it fetched, one
more request in each refresh of such a show, and without pushing out a regular season at the limit those
functions apply. [tmdb-usage.md](tmdb-usage.md) is about bounding these.

### Renumbering

TMDB can renumber episodes, and a mark or a position then points at another one. A mark has room for TMDB's
episode id, which whatever writes it takes from the stored episodes, because it cannot be recovered after a
renumbering. Whether TMDB keeps an episode's id when it renumbers has to be checked before relying on
it. Acting on a renumbering is in [tvmaze.md](tvmaze.md#renumbering).

## Order of work

Each step can ship by itself.

1. **Marks:** built. The rules leave specials' marks unread until step 3.
2. **Update Progress:** the choices and states, Up Next and Watched, their Undo, and season 0 positions. The
   web, the server and the conversion of season 0 positions (2a) are built. Flutter (2b) follows once the
   user has tried the web.
3. **Specials:** `startedAt`, season 0's dates, "+1 special", and specials in what remains and what is new.

## Not yet tried by the user

The steps built so far have been tested with each side against a mock of the other, not with a real device
and server. Remove a line once it has been tried.

- The upgrade, with the server and every device updated together: step 1 raises both database versions and
  the backup format, and an older MyTV refuses the new backups. Nothing looks different afterwards.
- A kept show's recommenders: with a phone offline, delete a show that has a "Recommended by" on the web, and
  change its rating on the phone. Reconnect and choose "Keep this". The show is back on the web with its
  "Recommended by".
- Update Progress on the web: Just this one, Skip and Not watched, a special, moving back over a watched mark,
  and Undo of each. Then the same marks on a phone after a sync, in its Up Next and episodes remaining.
- Watched on a card whose Up Next is an earlier episode set to Not watched, and its Undo.
- Update Progress on the web with the server unreachable, then reconnecting.
- A show whose position was in Specials before the upgrade: it is at S1 with nothing watched, and those specials
  are watched, on the web and on a phone.
