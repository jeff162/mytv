# Watched, skipped and special episodes

A show's position (`currentSeason`/`currentEpisode`) says everything up to it was watched and nothing after
it was. That is right for nearly every show, and wrong for three things:

- **Any order.** Episodes of some shows stand alone (Black Mirror), and nothing is wrong with watching them
  in any order.
- **Skipping.** An episode the user will never watch has to be called watched, or the show is never caught
  up.
- **Specials.** They have a timeline of their own, and may or may not be watched in step with the seasons.
  TMDB lists them as season 0, which every position is past, so a new one counts as watched when it airs.

Not built. The design is settled except for [To confirm](#to-confirm).

Finding episodes TMDB does not list yet is separate: [tvmaze.md](tvmaze.md).

## The model

**The position stays, and only the exceptions are stored.** Since almost everything is watched in order, most
shows have no exceptions, existing positions need no conversion, and a Watched click stays the small edit it
is. A row for every watched episode would make the common case pay for the rare one.

An exception is a **mark** on one episode: `watched`, `skipped` or `unwatched`.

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
  watched, which is untrue. It is also what a cleared mark is, so clearing needs no delete to sync.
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
  series too. Specials do not either: see [To confirm](#to-confirm).
- **`hasNewContent`:** the newest episode to air, regular or a special that counts, is unwatched. The rules
  against notification fatigue go on applying (_Notification System_ in
  [architecture.md](../architecture.md#notification-system-new-content)), and Finished Early stays silent.
- **`getUpcoming`** does not change. It already shows a dated special as Coming, and the special now brings
  the show back to Available when it airs, where today the date just disappears.

## Update Progress

The episode list shows each episode's state, and choosing one offers:

- **Watched up to here**, the default: moves the position, as Save does today. Not offered on a special.
- **Just this one:** marks it watched.
- **Skip**, or on one skipped, **Not watched**.

A skipped episode shows as Skipped here, where it can be undone, and nowhere else. "+1 special" opens Update
Progress at the specials. The Watched button on a card works as it does now.

Moving the position back clears the `watched` marks after it, since going back says the user is watching
those again. `skipped` marks stay. Undo restores both.

### Season 0 positions

- Flutter's Update Progress and Add Show save season 0 as season 1 (`_season < 1 ? 1 : _season` and the same
  in `add_show_dialog.dart`), so picking Specials E3 records S1 E3. Choosing a special becomes a mark in
  both clients, which removes the case.
- The web saves it as the position. The migration makes such a position S1 E0 with `watched` marks on the
  specials up to it.

## Storage and sync

One table in each client and the server, `episode_marks`: profile, show, season, episode, state, TMDB's
episode id and the edit time.

- **A mark's id is derived** from the show, season and episode, so two devices marking one episode make one
  row.
- **Marks are operations of their own**, and the newest edit of each mark wins. They leave `progressVersion`
  alone, so a mark and a progress edit made apart both apply.
- **The position keeps its rule**, farther wins. One device watching an episode another skips leaves it
  marked skipped. Both mean done, so this is accepted.
- **A watched mark also sets the show's `lastWatchedAt`.** A skip does not.
- **Marks go with their show:** deleted with it, and in the snapshot, backups (a new `backupFormat`), Merge and
  everything that lists the tables. Shares and recommendations do not carry them.

### Episode dates

Season 0's dates are not fetched today: `episodeDateSeasonTargets`, and Flutter's
`_episodeDateSeasonTargets`, take only seasons above 0. A show that has a season 0 needs it fetched, one
more request in each refresh of such a show, and without pushing out a regular season at the limit those
functions apply. [tmdb-usage.md](tmdb-usage.md) is about bounding these.

### Renumbering

TMDB can renumber episodes, and a mark or a position then points at another one. Marks record TMDB's episode
id from the start, because it cannot be recovered after a renumbering. Stored episodes drop the id today, so
keep it there too. Whether TMDB keeps an episode's id when it renumbers has to be checked before relying on
it. Acting on a renumbering is in [tvmaze.md](tvmaze.md#renumbering).

## Order of work

Each step can ship by itself.

1. **Marks:** the table, migration, sync, backups and rules in both clients, with fixture cases. Nothing
   writes a mark yet, so nothing visible changes.
2. **Update Progress:** the choices and states, Up Next and Watched, and season 0 positions.
3. **Specials:** `startedAt`, season 0's dates, "+1 special", and specials in what remains and what is new.

## To confirm

Filled in while writing the design, and not yet agreed with the user:

- An unwatched special does not stop a show archiving as Completed. Otherwise one unwatched special makes it
  Finished Early, which silences the next season too.
- An episode set back to unwatched before the position is Up Next only when nothing after it is left.
- Moving the position back clears the watched marks after it.
- Skip is only in Update Progress, not on cards.
