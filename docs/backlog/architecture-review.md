# Architecture document review

Makes [architecture.md](../architecture.md) easier to find things in. Outdated statements and history are
gone, and sync, hosting and the rules for shows have their own files ([sync.md](../sync.md),
[hosting.md](../hosting.md), [shows.md](../shows.md)). Every
section has been gone through: the others are tightened or read well enough as they are, and the one below,
in `shows.md`, is left.

## What is left

It is mostly accurate and usable as it is. It is deferred because it is long, dense with rules both clients
implement, and records many fixed bugs, so shortening it means checking each sentence against the web and
Flutter code.

| Section | Words | What it needs | Effort |
| --- | --- | --- | --- |
| [Episode marks](../shows.md#episode-marks) | 2,320 | Already has bold leads, but the rules for specials are spread over four parts of it. Gather them, and give the parts headings. Specials are the easiest rules to get subtly wrong, so work from the shared fixtures (`show-parity.json`, `episode-choices.json`). | Large |

## How to do it

- **Describe what is built, not how it got here**, and keep a reason that explains the current design.
- **Before cutting a reason, make sure a comment at that code carries it.**
- **Keep the names of sections and bold lead-ins** where possible, because code comments cite them. When one
  has to change, search for the old name and update what cites it.
