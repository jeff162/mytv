# Watch Now and Library rework

Watch Now becomes the shows the user is watching, whether or not an episode is out. Library holds
everything, with a filter for each state, and both pages get better ways to find a title. Both clients
get the same design.

The design under [Settled](#settled) is agreed. Search, sort, the letter strip and the status with its
rules (_Show status_ in [architecture.md](../architecture.md#show-status)) are built, and so are Watch Now's
tabs. Library's state filter is not: see [Order of work](#order-of-work).
[To settle](#to-settle) lists what the design leaves open.

## Why

- **Nothing means "interested, not started".** A show is added as `watching`, so Available Now fills with
  shows the user has not begun.
- **Watch Now follows episodes rather than intent.** A show leaves when the user catches up, and Library
  Active lists everything Watch Now does, so neither page answers "what am I watching?"
- **A caught-up show can go missing.** New Releases drops a show with more than one unwatched episode, so
  a followed show that gets two before the user acts is on neither section of Watch Now.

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
  position. It is on the Watch Now card and on every watching show's Library card, or a caught-up or
  suspended show could not be put aside.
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

The state filter is pinned with the search and sort, in both clients. Today's tabs scroll away with the
list, which leaves a sort on screen without the tab it belongs to.

Movies not yet watched are under Want to Watch, as well as on Watch Now's Movies tab.

Search and sort carry over (_Search and sort_ in [ui-patterns.md](../ui-patterns.md#search-and-sort)): a
search covers every state, and each state keeps a sort of its own. Choosing a tab or state starts a new
visit.

### Details

- **Shows with no TMDB data.** Nothing says what has aired, so they would always be Available. Their cards
  get "I'm caught up", which holds them in Caught Up until the user marks the next episode watched or says
  there is one. This is the one case of caught up that is stored.
- **Want to Watch on a paused source** stays under Want to Watch with a paused badge, and Suspended lists
  only watching shows. Otherwise pausing a source takes its shows out of the list of things to watch
  next, which is the list that shows what turning it on would bring.
- **Unarchive** puts a show in Want to Watch, because unarchiving shows interest and not a decision to
  start.
- **Update Progress** changes only the position, with a shortcut to the latest aired episode. Saving a new
  position on a Want to Watch show starts it.
- **Source reactivation goes.** Turning a source on unarchives the archived `caught-up` shows with
  something new, and `caught-up` is no longer stored. New Releases already lists a completed show with
  something new, and archiving is the user's decision.

## To settle

1. **The page filter with the state filter.** Library reads different filter groups on Archive than on
   its other tabs (_Page filter_ in [architecture.md](../architecture.md#page-filter)). Recommended: All,
   Want to Watch and Archive offer Type, because they hold movies too.

2. **The card of an unwatched movie in Library.** Library shows a movie only once watched, so Want to Watch
   needs a card for one not watched. Recommended: the Library card with the availability line of the Watch
   Now movie card in place of the progress line, and Watched in place of Start Watching.
3. **The new-episode badges on Library's tabs.** A tab's count is a filter for New only today. A watching
   show with something new is on Watch Now, so the counts may earn a place only on Suspended and Archive.

[watched-episodes.md](watched-episodes.md) replaces the position with a set of watched episodes. The two
fit together, since this makes caught up something worked out, but both change the same rules, so they
should not be built at the same time.

## Order of work

Library's state filter, tried in both clients. Until then, a caught-up show and a Want to Watch show are
both in Library Active, and the cards carry Start Watching, There's More and Watch Later.

The held layout, search, sort and letter strip are keyed by what a page lists (`useHeldLayout` and
`HeldLayoutBuilder`, `SortList`), so a new tab or state gets a layout and a sort of its own by adding a
key. `SortList` and the page filter's pages are named after today's Library tabs and change with them.

### Not yet tried by the user

What tests cannot judge in the steps built so far. Remove a line once it has been tried.

- The migration on real data: what becomes Want to Watch, and the caught-up shows that return to Available.
- Watched and Watch Later meeting in sync: offline on a phone mark an episode watched, on the web choose
  Watch Later, then reconnect. The show is Watching with the episode counted.
- On a phone, light and dark: the bookmark and Watch Later, Start Watching, the search box and sort fit and
  read well; the search box does not zoom the page; the letter strip follows a drag.
- Watch Now's tabs in both clients, phone width and desktop, light and dark: three tabs, the Caught Up groups and
  a Coming date fit and read well, and Available is clear under New Releases without a heading.
- Pull to refresh on Android and on an iPhone's home screen, and where its spinner appears on Library
  (`edgeOffset`, set by estimate).
