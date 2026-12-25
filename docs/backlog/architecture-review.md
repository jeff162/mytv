# Architecture document review

[architecture.md](../architecture.md), [sync.md](../sync.md) and [hosting.md](../hosting.md) are mostly
accurate, but at about 32,000 words together it is hard to find or take in any one fact. The plan was
three passes, each reviewed before the next starts. Pass 1 (correct and trim) and pass 2 (move sync and
hosting out of `architecture.md`) are done.

## What to keep

- **Describe what is built, not how it got here.** Rejected options and earlier designs are in git
  history.
- **Keep a reason that explains the current design** and would make sense to someone who never knew the
  history. "Caught up is not stored, because a stored copy goes stale the day an episode airs" stays.
  "Status used to mix two things" goes.
- **Say each thing once.** [PROJECT_OVERVIEW.md](../PROJECT_OVERVIEW.md) has the short version of the
  product model and sync, and links here for the full rules.

The decision log and the overview were cleaned up this way in December 2026.

## Pass 3: tighten each section

`sync.md` is done. Next is _Sharing & Import Bundles_ in `architecture.md` (about 4,700 words), and then
`hosting.md`.

Break up the long paragraphs (9 are over 250 words, 7 of them in `hosting.md`, where the longest, on HTTPS
through Caddy, is 672) and cut detail the code or its comments already explain, such as
function-by-function walkthroughs.

This is the riskiest pass. Many sentences record a bug that was fixed, so check each claim against the
code, and before cutting a reason make sure a comment at that code carries it.

Keep the names of sections and bold lead-ins where possible, because code comments and other docs refer
to them by name ("Pull, then push", "Headless Linux server packages"). When one has to change, search for
the old name and update what cites it.
