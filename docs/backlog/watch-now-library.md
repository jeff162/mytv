# Watch Now and Library rework

Watch Now becomes the shows the user is watching, whether or not an episode is out. Library holds
everything, with a filter for each state, and both pages get better ways to find a title. Both clients
get the same design.

The design under [Settled](#settled) is agreed and not built. [To settle](#to-settle) lists what the
design leaves open, each with a recommendation.

## Why

- **Nothing means "interested, not started".** A show is added as `watching`, so Available Now fills with
  shows the user has not begun.
- **Watch Now follows episodes rather than intent.** A show leaves when the user catches up, and Library
  Active lists everything Watch Now does, so neither page answers "what am I watching?"
- **A caught-up show can go missing.** New Releases drops a show with more than one unwatched episode, so
  a followed show that gets two before the user acts is on neither section of Watch Now.
- **Long lists are hard to move through.** Neither page has a search, a choice of order or a way to jump.

## Settled

### States

A show's state is what the user has decided about it. Whether they are caught up follows from their
position and what has aired, so it is worked out rather than stored.

| State | Enters when | Listed, besides Library |
| --- | --- | --- |
| **Want to Watch** (new) | added, accepted from a recommendation, or Watch Later | nowhere else |
| **Watching** | Start Watching, or an episode is marked watched | Watch Now: Available or Caught Up |
| **Archived** | archived, as completed or finished early | New Releases, if completed and something new airs |

- **Want to Watch is a stored status.** "Added but never watched" cannot describe a show put aside
  partway through.
- **Suspended is not a state of the show.** It comes from the show's source and covers the state beneath
  it, so turning the source on puts the show back where it was. A watching show on a paused source leaves
  Watch Now, because it cannot be watched, and New Releases lists it if something airs meanwhile.
- **A new show starts as Want to Watch**, unless the user enters a position or chooses Start Watching
  while adding it.
- **Watch Later** takes a show off Watch Now without archiving it. It becomes Want to Watch and keeps its
  position.
- **Existing shows:** one with no watched episodes and no last-watched date becomes Want to Watch. Every
  other show that is not archived becomes Watching.

### Watch Now

One row of tabs, **Available | Caught Up | Movies**, replaces the Shows and Movies selector and the
Available Now heading. Two rows would be one too many on a phone.

- **Available:** watching shows with an aired episode left. A caught-up show comes back here by itself
  when something airs, with the NEW badge and without Start Watching, because the user already follows
  it. However many episodes have aired, it is listed.
- **Caught Up:** watching shows with nothing to watch yet, grouped by what they wait for: **Coming**
  (next air date first), **No date yet** and **Ended**. Ended shows offer Archive, so they do not pile up.
- **Movies:** as today.
- **New Releases** stays above Available, only for shows not being watched: archived as completed, or on
  a paused source. The notification-fatigue rules (_Notification System_ in
  [architecture.md](../architecture.md#notification-system-new-content)) go on applying there.

A new season of a watched show therefore arrives without asking first, where New Releases asked. Watch
Later is the answer for a season the user does not want yet.

### Library

Library holds every title, so "where is that show?" has one answer. A state filter replaces today's tabs:
**All | Want to Watch | Watching | Suspended | Archive**. It starts on Want to Watch and is remembered,
which keeps the page about what to watch next without hiding the rest.

Movies not yet watched are under Want to Watch, as well as on Watch Now's Movies tab.

### Finding things

- **Search** in the page header, narrowing the list as the user types. On Library it covers every state,
  whichever filter is chosen.
- **Sort**, remembered for each page on the device. Watch Now: last watched, recently aired, title,
  episodes left. Library: title, recently added, service.
- **A letter strip** down the edge while sorted by title, to jump through a long list on a phone.

Choosing a tab, state, search or sort starts a new visit, so the list re-sorts then and otherwise holds
still (_Lists hold still during a visit_ in
[ui-patterns.md](../ui-patterns.md#lists-hold-still-during-a-visit)).

## To settle

1. **Shows with no TMDB data.** Nothing says what has aired, so they would always be Available.
   Recommended: their cards get "I'm caught up", which holds them in Caught Up until the user marks the
   next episode watched or says there is one. This is the one case that still needs to be stored.
2. **Want to Watch on a paused source.** Recommended: it stays under Want to Watch with a paused badge,
   and Suspended lists only watching shows. Otherwise pausing a source empties it out of the list of
   things to watch next, which is the list that shows what turning it on would bring.
3. **Where Unarchive puts a show.** It sets `watching` today. Recommended: Want to Watch, because
   unarchiving shows interest and not a decision to start. Undoing an archive still restores the state
   it had.
4. **Update Progress.** It sets Watching or Caught Up today. Recommended: it changes only the position,
   with a shortcut to the latest aired episode, and saving a new position on a Want to Watch show starts
   it.
5. **Source reactivation.** Turning a source on unarchives the archived `caught-up` shows with something
   new, and `caught-up` would no longer be stored. Recommended: drop it, since New Releases already lists
   a completed show with something new, and archiving is the user's decision.
6. **Edits that meet in sync.** Watch Later on one device and Watched on another can both be waiting.
   Watched carries a position and a progress version; a status change alone does not. Decide which wins,
   and confirm neither loses the position.
7. **Caught Up when an ended show returns.** Recommended: nothing special. TMDB's status and dates decide
   its group each time.
8. **The page filter with the state filter.** Library reads different filter groups on Archive than on
   its other tabs (_Page filter_ in [architecture.md](../architecture.md#page-filter)). Recommended: All,
   Want to Watch and Archive offer Type, because they hold movies too.

## What it touches

- **The status value:** `ShowStatus` and the Flutter payload helper, the server's inserts and sync
  applier, every default of `watching`, and a migration in both databases. Archived `caught-up` rows
  become `completed`.
- **The rules, in both clients:** `watchNowSections`, `libraryGroups`, `hasNewContent` and the badges,
  `getWatchedProgressUpdate`, `isCompletedArchive` and source reactivation, with the
  `show-parity.json` cases that hold them together.
- **Where a show enters or changes state:** Add Title and its search badges, Accept, share import and the
  household inbox, Update Progress, Archive and Unarchive, Start Watching.
- **Backups:** an export holds the new status, and an import of an older one maps it as the migration
  does.
- **Docs:** a new ADR, since [ADR-019](../decisions.md) reads the stored `caught-up`; _Notification
  System_ and _Where a movie lives_ in architecture.md; the parity rows; and the user guide.

[watched-episodes.md](watched-episodes.md) replaces the position with a set of watched episodes. The two
fit together, since this makes caught up something worked out, but both change the same rules, so they
should not be built at the same time.

## Order of work

1. **Search, sort and the letter strip** on today's pages. They do not depend on the states.
2. **The status and its rules:** the migration, sync, the shared rules and their fixtures, in both
   clients and the server together, because a client that does not know Want to Watch would misplace it.
3. **The pages:** Watch Now's tabs and Library's state filter, each tried in both clients before the next.
   Until this lands, today's pages need a place for Want to Watch: Library Active.
