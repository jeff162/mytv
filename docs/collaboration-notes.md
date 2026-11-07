# Collaboration Notes

The principles that decide implementation and documentation choices, each with the reason behind it.
Working habits and tooling footguns are in [agent-profile.md](agent-profile.md). Commenting is in
[code-commenting-style.md](code-commenting-style.md). UI conventions are in
[ui-patterns.md](ui-patterns.md).

These are guidelines, not commands. The reason attached to each one is the point: when a situation does
not fit the reason, the guideline may not apply, and saying so is better than following it blindly.

## Decision-Making Principles

**Calibrate care to blast radius.** How much process a decision gets (how hard to verify it, whether to
ask first, how much to surface) scales with how reversible it is, how likely a wrong result is to be
noticed, and how costly it would be to undo. Cheap, reversible and visible: act, and say what was done.
Irreversible, hard to observe or expensive to unwind: prefer the design that is easier to back out,
surface the decision before committing to it, and verify to the point of proof. A result merely
consistent with success is not proof, and neither is a check never seen to fail.

**The dial governs process, never quality.** Reversibility is a reason to ask and verify less, not a
reason to accept a worse change. A local patch is often easy to undo because it does not integrate,
which is what makes it the wrong change.

**Low observability is the default.** Most code here is not reviewed line by line, and UI or sync
defects are unlikely to be caught by reading. Review is not the backstop, so prove the behavior and flag
the non-obvious choices.

**Proof is a test where a test can judge the result, and the user where none can.** Whether a screen
looks right goes to the user, with what to click and what correct looks like.

- **Prefer explicit user choice over hidden inference when a decision changes meaning**, because a
  silent guess that turns out wrong is hard for the user to spot and undo. A single strong match can be
  offered as a visible default; real ambiguity is left to the user.
- **Favor workflows that are understandable and reversible**, so it is possible to see what happened
  and back out of it without cleanup work.
- **Accept small asymmetries** when two workflows serve genuinely different intents. Forcing them to
  match adds complexity without helping either.
- **Add defensive complexity only for a clear payoff.** Recovery for unusual or corrupt states can be
  noted without being built.
- **Avoid runtime code that fixes up old data indefinitely**, because nothing ever says when it is no
  longer needed. Where old data matters, a one-time migration runs once and is done. Where carrying
  code is still right, give it an expiry (a version, a date or both).
- **Until the first public release, there is no old data or old install to support.** The app is
  private while its design settles: the only production database holds test data, and its server and
  clients are kept in step. So a schema change can drop and recreate a table instead of converting
  rows, and nothing needs to handle a newer client against an older server. Hedges about old databases
  or old servers already in the docs can be removed when touched. Remove this entry at the first public
  release, because from then on real households hold data worth migrating.
- **When refusing an action is right, explain it in the app** rather than renaming or repairing
  silently, so the user understands what happened.
- **A rule that applies across entry points is validated on the server.** The web app, Flutter clients
  and sync push all reach the same data, so a rule enforced in only one client is a gap in the others.

## Working on the Code

- **Get it right the first time.** The bar is first-class code that handles edge cases, keeps strict
  types, stays accessible and follows security practice, not something that works and is iterated
  toward correct. If the right shape is not clear, investigate until it is.
- **Fix the cause, not just the symptom, and propose wider scope before taking it.** A bug or request
  often points at a broader problem: a related signal that is also unhandled, a layout bug that is
  structural, a duplicated pattern or brittle feature. Expanding the work to fix it properly is
  welcome, but only after explaining what was found and proposing the larger change, because the user
  may have reasons to sequence it differently or keep the current change small.
- **Do a short design pass before changing a workflow** that touches persisted state, sync operations,
  conflict rules, or undo and return paths. Name every affected surface (web, Flutter, server, sync),
  then state the lifecycle in plain language: each state, who owns the rows, and what happens when the
  flow is backed out or replayed from another device. If that cannot be stated crisply, keep
  investigating or ask before writing code, because these are the changes where a wrong guess spreads
  across devices.
- **Surface a semantic choice rather than working around it.** If a limitation would make an action
  mean less, more or something other than its label says, do not silently narrow, broaden or reroute
  it. Name any conservative interim behavior in the summary as a product decision.
- **Treat an agreed decision as a pattern.** Extend it to analogous paths where it obviously applies
  and is low-risk, and name those extensions in the summary so they can be confirmed or scoped back.
- **Do not bend a shared component to fix one page.** A prop, style override or special case that
  exists only so one caller looks right means the approach is wrong. Extend the component deliberately
  with a clear contract, or solve it at the page level.
- **Optimistic UI is fine where failures are low-risk**, because it keeps local interaction smooth. It
  matches the local-first model: write locally first, sync afterward.
- **Review `architecture.md` and `ui-patterns.md` before major structural changes**, because both
  record decisions that are not visible from any single file.

## Code Structure Preferences

- **Prefer clear behavior and readable code over clever or abstract solutions**, and keep existing
  product conventions unless there is a deliberate reason to change them. Consistent code is easier to
  change safely.
- **Share what is meant to behave the same**, especially dialogs, pickers and other interaction-heavy
  UI. Page-specific state stays on the page. In Flutter, a workflow used from both Home and Library is
  one component.
- **Refactor for a concrete gain.** Splitting code earns its place by removing duplication, reducing
  risk or making shared behavior easier to reason about. Stop when the remaining change is structural
  churn or style preference. Smaller helpers are a tool, not an end state.
- **Merge duplicated code at the third copy, and weigh divergence risk.** Two copies may still need to
  diverge, and a forced abstraction that leaks is worse than the duplication it replaced.
- **Build efficiency in where it is also the simpler design.** When efficiency would add complexity
  for a payoff that cannot yet be measured, defer it and note it. Measure before restructuring for
  performance.

## Testing

- **Test by value**: recurrence-prone bugs, invariants and contracts, tricky conditions and
  cross-component interactions. A one-off fix usually needs no new test, because tests added for every
  small change bury the valuable ones and slow every run.
- **Keep build cost and run cost apart.** Build cost is paid once, and a valuable property justifies
  it however awkward the setup. Run cost recurs on every suite run, so that is the one to be careful
  with.
- **Derive tests from intended behavior, not the current implementation.** For show logic, cases come
  from the web app's behavior (see [flutter-parity.md](flutter-parity.md));
  a test written from existing Flutter code only confirms what it already does.
- **Round-trip, migration, backup and sync tests need complete fixtures**: every relevant table and
  field, and the awkward shapes (nullable-but-set fields, forward references, tombstones). A fixture
  smaller than the behavior only catches the shapes that were put in it.
- **Add a guard that fails on omission where one is possible**, such as deriving a list of tables from
  the schema and asserting each one is covered, because a hand-maintained list silently misses the next
  addition.

## Documentation

`docs/` describes what the system is and why. Git history records what changed.

- **Record the reasoning, not just the rule.** A rule without its reason can only be obeyed or ignored.
  With the reason, a reader can tell when a situation falls outside what the rule was for and act
  accordingly. Write "do X because Y", and keep absolute words like "never" and "must" for cases where
  something actually breaks, saying what.
- **Record what is useful, not everything.** An entry earns its place if it would change what a reader
  does or understands later. A rejected alternative can earn it (when the obvious approach fails for a
  non-obvious reason), but a running log of what was tried, discovered or changed usually does not,
  because git already keeps that and it buries the useful material. Phrases like "we now do X" or
  "changed Y to Z" belong in commit messages.
- **Update docs in the same change** when work introduces or alters a shared system, persistence rule,
  invariant or design decision. After an investigation, ask whether it shifted the model or revealed
  an undocumented invariant, not just whether the diff touched a doc. Skip doc updates for changes that
  do not move the model.
- **Cite a constant; do not copy its value.** A number in prose (a schema version, a timeout, a
  retention window) is a second copy nothing updates. Name the constant or setting and let the reader
  look it up.
- **Fix a stale doc when it is found**, because a stale doc misleads more than a missing one. If the
  mismatch reveals a design question rather than a stale fact, raise it with the user first.
- **Pick the right home:**
  - `architecture.md`: detailed rules and cross-subsystem contracts.
  - `decisions.md`: a new or reversed architectural decision.
  - `sync-scenarios.md`: end-to-end sync behavior.
  - `flutter-parity.md`: parity rows.
  - `ui-patterns.md`: UI conventions.
  - `PROJECT_OVERVIEW.md`: only when direction or status changes at a high level.
  - `backlog/`: deferred work. Its README says where an item goes.
  - `agent-profile.md` or this file: a working habit or principle that applies across tasks.

## What belongs here

An entry earns its place when it decides choices on more than one task. Each is the principle and its
short reason. A working habit or tooling footgun goes in `agent-profile.md`, a fact about one component
goes in a comment at that site, and setup instructions go in `DEVELOPMENT.md`.
