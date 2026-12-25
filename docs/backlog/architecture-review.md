# Architecture document review

[architecture.md](../architecture.md) is mostly accurate, but at about 34,900 words it is hard to find or
take in any one fact. The plan is three passes, each reviewed before the next starts. Pass 1 is
done.

## What to keep

- **Describe what is built, not how it got here.** Rejected options and earlier designs are in git
  history.
- **Keep a reason that explains the current design** and would make sense to someone who never knew the
  history. "Caught up is not stored, because a stored copy goes stale the day an episode airs" stays.
  "Status used to mix two things" goes.
- **Say each thing once.** [PROJECT_OVERVIEW.md](../PROJECT_OVERVIEW.md) has the short version of the
  product model and sync, and links here for the full rules.

The decision log and the overview were cleaned up this way in December 2026.

## Pass 1: correct and trim

Fix outdated statements and remove history, without moving anything.

- **Plans that are already built.** _High-level shape_ says the server is the live source of truth and
  local databases are the long-term direction, but the Flutter app already works that way. _Local-First
  Sync Model_ and _TMDB key provisioning for native clients_ open with "intended" designs, and the key
  concepts in the sync section say what "should" happen. Check each against the code and state what is
  true.
- **History.** Known places: the removed browser-storage harness (`localLibrarySync.ts`) in _Local-First
  Sync Model_, the earlier setup page in _Local App Hosting_, the earlier specials rule in _Episode
  marks_, and why import bundles were generalized in _Cross-system backup warnings_. Searching for "used
  to", "earlier", "was removed", "currently" and "now" finds others, though many of those matches are fine.

## Pass 2: split the file

- Move _Local-First Sync Model_ (about 8,100 words) to `docs/sync.md`.
- Move _Local App Hosting_, _Desktop App_ and _Headless Linux server packages_ (about 6,600 words
  together) to `docs/hosting.md`.
- Keep the `LibraryContext` and `RecsContext` text in `architecture.md`, under a heading for the web app. It
  sits at the end of _Desktop App_ but is not about it.
- Leave a short summary and a link for each in `architecture.md`.
- Update what points at the moved sections: links and anchors in the other docs, code comments that name
  a section of `docs/architecture.md`, cross-references in italics within the file (_Who a profile belongs
  to_ below), the "Which doc to read" table in `AGENTS.md`, and "Pick the right home" in
  `collaboration-notes.md`.

## Pass 3: tighten each section

Break up the long paragraphs (19 are over 250 words, and the longest, on private and waiting profiles in
the sync section, is 813) and cut detail the code or its comments already explain, such as
function-by-function walkthroughs. Start with sync, then _Sharing & Import Bundles_ (about 4,700 words).

This is the riskiest pass. Many sentences record a bug that was fixed, so check each claim against the
code, and before cutting a reason make sure a comment at that code carries it.
