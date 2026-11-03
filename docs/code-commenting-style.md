# Code Commenting Style

Comments explain why code exists and how to think about it, not what it does. Low-value comments add
noise without keeping the reasoning that prevents regressions. MyTV changes fastest around sync, show
rules and shared UI, so comments there need to capture the model behind the code.

## Core Principles

- Explain **intent and design**, not implementation details.
- Focus on **why**, not **what**.
- Prefer **a few high-value comments** over many low-value ones.
- Treat comments as a way to expose the **mental model** behind the code.

## Two Levels of Comments

### System-level comments (most important)

Use one when a file holds a non-obvious model, such as:

- a state model or state machine
- coordinated behavior across several functions, effects or widgets
- ordering, selection or drag-and-drop
- persistence or sync logic
- business rules or invariants

Write **one comment per system**, not per function, and place it at the system's entry point: the top
of a module or component, above a key function, or above an initialization effect. Short bullets
covering what the system governs, its invariants and its constraints work well.

The goal is that a reader understands the system without reverse-engineering several functions. Entry
points are where a maintainer decides whether a change is safe; if the reasoning is only implicit across
helpers, the code is easy to "simplify" into a regression.

A file that is simple or localized may need no top-level comment at all.

### Local comments (use sparingly)

Use these only for:

- tricky or non-obvious logic
- workarounds or edge cases
- subtle interactions with an API, platform or UI behavior
- a deliberate exception to a pattern the rest of the code follows

Keep them short and directly above the code they explain.

### The deliberate exception

A workaround is code that is wrong but necessary. An exception is code that is correct and looks wrong,
and its comment does a second job: telling the reader not to copy it. Contributors are expected to find
the closest existing implementation and match it, so an unexplained divergence gets copied into a case
where it does not apply, or "fixed" back into line and its reason lost. Say which pattern is being
departed from, why this case differs, and what breaks if the divergence is removed.

Unlike the docs, a code comment may keep the failure that motivated it. A line of code has no git log
beside it, and the account of what went wrong is often the only thing between the fix and someone who
finds it puzzling.

## Client and Server Guidance

**Client code (React and Flutter)** comments explain interaction models, coordination between state,
effects and widgets, user workflows, and how local state syncs with the server. Avoid commenting JSX or
widget-tree structure and obvious rendering.

**Server code** comments explain API contracts and differences between endpoints, data semantics and
normalization, invariants and ordering rules, and filtering logic that is not obvious from the query.
Avoid commenting simple CRUD unless it enforces a non-obvious rule.

## When to Add a Comment

- Several parts of the file work together to implement a behavior.
- There is an implicit model that is not visible from any one piece.
- A future reader would ask "why is this done this way?"
- Changing the code without the context could introduce a bug.

## When Not to

- Restating what the code does.
- Obvious or self-explanatory logic.
- Structural labels like "Render", "Header" or "Row 1".
- A comment on every function or block.

If unsure whether a comment adds value, skip it.

## Style

- Prefer short bullets over paragraphs, and direct, high-signal wording.
- Do not repeat the same explanation in several places; keep related reasoning together near the code
  it explains.
- **Earn "must" and "never" or drop them.** These read as hard requirements, and a reader expects the
  consequence of breaking one. Use them where something actually goes wrong and say what. Where a thing
  is merely unnecessary, say that instead. An unearned "must" teaches the reader to discount the rest.

## Examples

Good, system-level (Dart):

```dart
// Opportunistic sync:
// - Local mutations request a debounced sync; the first watched action uses a
//   shorter delay so single updates reach the server promptly.
// - After a failure that looks like "server unreachable", requests wait out
//   a fixed gap; manual sync ignores it.
// - At most one sync runs at a time; a request during a run schedules one
//   follow-up rather than queueing many.
```

Good, local (TypeScript):

```ts
// Prevent the input's blur from hiding suggestions before the click lands.
onMouseDown={(e) => e.preventDefault()}
```

Bad:

```ts
// Loop through shows
for (const show of shows) {
```

```dart
// Set loading to true
setState(() => _loading = true);
```
