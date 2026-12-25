# Architecture document review

Makes [architecture.md](../architecture.md) easier to find things in. Outdated statements and history are
gone, and sync, hosting and the rules for shows have their own files ([sync.md](../sync.md),
[hosting.md](../hosting.md), [shows.md](../shows.md)). Every
section has been gone through: the others are tightened or read well enough as they are, and the four below
are left.

## What is left

Each of these is mostly accurate and usable as it is. They are deferred because they are long, dense with
rules both clients implement, and record many fixed bugs, so shortening one means checking each sentence
against the web and Flutter code. Any one can be done alone. In the order they are worth doing:

| Section | Words | What it needs | Effort |
| --- | --- | --- | --- |
| [TMDB data is stored, not looked up](../architecture.md#tmdb-data-is-stored-not-looked-up) | 1,100 | Much of it repeats the header comments of `titles.ts`, `titleSync.ts` and `titleRefresh.ts` in `server/`. Keep the model (one shared copy, the newest fetch wins, when a refresh runs), group it under storing, syncing and refreshing, and cut the mechanics. | Small |
| [Source scoping](../architecture.md#source-scoping-per-profile-vs-household) | 1,150 | The server's half repeats `householdSources.ts` and `privateProfiles.ts`. The Flutter half (switching offline, a list that is gone) needs checking against `sync_orchestrator.dart` before it is cut. Wants subheadings: joining and leaving, on a device, private profiles. | Medium |
| [Titles: TV and movies](../shows.md#titles-tv-and-movies) | 1,570 | Three subjects in one list: what makes two titles the same, combining copies, and how movies work. Split it so. The availability rules repeat `movieAvailability.ts`, and combining repeats `titleCopies.ts`. About ten code comments cite the section by name. | Medium |
| [Episode marks](../shows.md#episode-marks) | 2,320 | Already has bold leads, but the rules for specials are spread over four parts of it. Gather them, and give the parts headings. Specials are the easiest rules to get subtly wrong, so work from the shared fixtures (`show-parity.json`, `episode-choices.json`). | Large |

## How to do one

- **Describe what is built, not how it got here**, and keep a reason that explains the current design.
- **Before cutting a reason, make sure a comment at that code carries it.**
- **Keep the names of sections and bold lead-ins** where possible, because code comments cite them. When one
  has to change, search for the old name and update what cites it.
