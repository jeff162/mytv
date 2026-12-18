# Agent Profile

Working habits, environment facts and tooling footguns that apply across tasks. Read it before starting
substantial work; a quick question does not need it. Each entry is the habit and its short reason.
Decision principles are in [collaboration-notes.md](collaboration-notes.md).

If a point here conflicts with `AGENTS.md`, `CLAUDE.md` or another doc, follow the stricter instruction
and point out the conflict.

## Collaboration Defaults

- No git writes (`add`, `commit`, `push`, `reset`, branch changes) unless the user explicitly asks for
  that action, and do not offer to commit. The user handles commits and pushes, and an offer in every
  summary is noise. Leave changes in the working tree. Read-only git is fine.
- The exceptions are `stash` / `stash pop` (for example to look at the committed version and put the
  work back) and `rm` to delete a file, because both leave nothing that cannot be put right before a
  push. Never use git in a way that discards uncommitted work.
- Nothing personal goes into the repository: no personally identifiable information of any kind
  (names, email addresses, accounts), and no details of the owner's own setup (host names,
  addresses, tailnet names, paths) seen in `notes/`, `.env` files or a session. Examples, test values
  and docs use made-up values (`tv.home.arpa`, `192.168.1.50`, `/home/pat`). The repository is
  public, and a real value in an example also reads as a recommended one. The owner's name, in the
  authorship and copyright lines (SPDX headers, `author` and `maintainer` in `package.json`), is the
  exception, and so is the project's own address there (`@duck.com`); copy them as they are. Any
  other address of the owner's, such as one an agent's account or session shows, never goes in.
  The pre-commit hook checks staged files against the owner's own list in `notes/`
  (`scripts/check-personal-data.js`); a match means the value is real, so replace it.
- The user may edit files between prompts, so re-read a file before changing it rather than relying on
  a read from an earlier prompt.
- Default delivery: make the change, run the relevant checks, report the result, and stop.
- A "why not X?" question scopes the work to X: answer it, propose the smallest change that addresses
  it, and offer a larger design as an option, because an unrequested investigation is a cost the user
  pays.
- End with a recommendation, not a menu. Give one position with its reasoning and name alternatives
  only to say why they lose, because a list of options hands the decision back without helping make it.
- A new complication does not overturn an agreed principle. Check whether it contradicts the principle
  or only complicates it; usually the answer is to keep the principle and fill the gap the
  complication exposed. If it really does break the principle, say so plainly.
- In a design discussion, work out the ideal way the feature would work to give the user the experience
  intended, and argue from that. What the code does today, and how big a change the design would be,
  come after the design is settled, when deciding how to implement it, because bringing them in earlier
  bends the design toward what already exists.
- Settle any either/or inside a proposal before asking for the go, and say when the work changes
  existing look or behavior, because approval is read as approving the whole proposal as described.
- Repeat any question for the user in the closing summary, because one buried mid-answer is easily
  missed.
- If a question implies an audit, finish the whole audit before answering, because findings surfaced
  one per turn each cost a round trip.
- When something will not work after a couple of attempts, stop and report what was tried and what
  happened, so the user can decide whether to clear the block, take over, or have the agent keep going.
- Before reporting a change done, re-read the request and what the session already established, because
  otherwise the report is checked against a paraphrase.
- When a reply removes a premise, re-derive what rested on it before editing anything.
- Check a fact before writing it down, because a confident sentence in a doc or comment stops the next
  reader from checking.
- Fix unambiguous small errors (typos, broken markdown, a file being edited that is off its formatter)
  when found, whoever caused them, and list them. Leaving one for later only means it is found again.
  Rewording or restructuring the user's prose still needs asking.
- When asked to clean up a doc, remove or rehome everything identified as not belonging, in the same
  pass. Leaving known junk behind does not make the document more usable.
- Add text, comments, doc notes or tests only when something goes wrong without them. Unneeded material
  builds up and hides what matters.

## Investigation Strategy

- Open the thing before reasoning about it, because a name does not say what a component, file or
  function actually does.
- The git status shown at session start can be stale, since the user commits between and during
  sessions. Run `git status` / `git log` before describing branch or working-tree state.
- Use `git show HEAD:path` or `git diff HEAD -- path` to see the committed version, because the working
  tree often carries uncommitted work.
- The user may have files open with unsaved edits. Before rewriting a file the user is likely editing,
  check whether it is open in the IDE; an on-disk change produces a save conflict in the editor.
- `.env` files are optional overrides and may point at a different database or port, so check which
  database the server or client is using before querying live state.
- When a defect is found, look for other call sites and code with the same shape before closing it,
  because the reasoning that produced one instance usually produced others. The web app and Flutter
  client implement the same rules on purpose, so a show-logic bug in one is checked in the other.
- Knowing how a symptom is produced is not knowing why the precondition held. Find the line that
  produces it and check the data meets that line's preconditions. With the cause unproven, prefer a fix
  that is correct either way.
- A correctness reading misses structural defects, so also ask of a diff: is everything inside a
  transaction part of what the transaction is for; is a durable state being used as an event; is a
  transient state (connected, in flight) gating a durable decision; is one judgement made in two places.
- Record a decision as the invariant that survived it ("cursor ACK happens only after local apply"),
  because a recorded rejection does not fire when someone later adds a step.
- Drive a browser when it adds information needed to track down a bug or work out how to make a change.
  Start with the cheapest thing that can answer the question: reading the code, then a service call or
  unit test, then a script on the browser helper that prints text. Use a step-by-step DevTools session
  only when a script cannot answer it, because every step costs a call and a large result.
- Tear down only the processes or ports started for the session, never by process name, because the
  user's own dev server may be running on the same machine.

## Implementation Bias

- Recommend a cleanup that reduces drift or repeated bug fixes plainly, because maintainability is the
  standard; the open question is scope and sequencing, and wider scope is proposed before it is taken.
- Repeated near-identical plan steps ("wire X into A, B and C") are the signal to build the shared piece
  first, because pasted copies drift before a consolidation pass arrives.
- Thread a new field on a shared callback or prop through every call site, so the contract has one
  shape.
- When removing a condition that looks wrong, ask what else it was doing, because it may be holding up
  something its stated purpose does not mention (an ordering, a rate limit).
- An endpoint is reachable whether or not the app's own client calls it, so never grade a server-side
  gap by what the UI does.
- Deliver work tests cannot judge (how a screen looks) in small pieces the user can try as they land,
  because each visual defect costs a full round trip.
- A dependency refresh includes major-version jumps. Order the hard ones later and say how each will be
  verified, rather than leaving them out, because falling behind makes every later upgrade harder.

## Verification And Tests

A small, local fix gets no new test by default: run the existing suite and lint. The test-writing
entries apply once a test has earned its place (`collaboration-notes.md` → *Testing*). Commands are in
`DEVELOPMENT.md`.

### Running

- Scope the run to what the change can reach: the affected tests plus typecheck for a confined change,
  the full suite for something shared (a migration, sync, show rules). A docs-only edit needs no suite.
- Investigate a failed run before re-running it, because a green re-run destroys the state that
  explained the failure.
- Flutter's `session_bootstrap_test.dart` can fail on a busy machine until
  [its timing is fixed](backlog/misc.md#flutter-session-bootstrap-tests-fail-on-a-busy-machine), so run the
  Flutter suite with nothing heavy beside it.
- Redirect a long test or build run to a file in the session scratchpad and read the file, rather than
  piping into `tail` or `grep`, because the pipe discards the evidence an unexpected failure produces.
- To verify a change, run the tests that cover it. Where no test can judge the result, hand it to the
  user with what to click and what correct looks like. The user tests changes anyway, so do not drive a
  browser, headless or scripted included, to repeat that.
- The exception is a new or reworked web page or a visual change that has already come back once: look
  at it with one short script on the browser helper (`scripts/browser-helper.js`) and a cropped
  screenshot, because layout defects otherwise cost the user a round trip each.

### Environment

- Under WSL the wall clock can step backwards by a second or more between reads, so use monotonic
  timers for timing and do not rely on timestamps alone to order rows created close together.
- SQLite cannot change a column's default on an existing database, so upgraded databases keep the old
  default while fresh installs get the new one. Make insert paths state the column explicitly.
- The Bash tool's working directory persists between calls and is shared by parallel calls, so use
  absolute paths, and run anything that must start in `clients/flutter/` as its own command.
- For a runtime check, start a throwaway server with its own `DB_NAME`, `CACHE_DIR` and `PORT` so the
  user's database and running dev server are untouched. Stop it through the pidfile written next to
  the database (`test.db` → `test.pid`); a `pkill` by process name can hit the user's own servers.
- `vite build` rewrites `dist-electron/` even with another `--outDir`, so a build for a check goes
  through the browser helper, which leaves the Electron plugin out.
- VS Code sets `ELECTRON_RUN_AS_NODE=1` in its shells, which makes a packaged Electron app run as
  plain Node ("bad option: --no-sandbox"). Launch it with `env -u ELECTRON_RUN_AS_NODE`, set
  `PORTABLE_EXECUTABLE_DIR` to a scratch folder so it keeps its data there, and start it from that
  folder: it also loads `.env` from the working directory, and the repository's `DB_NAME` there would
  point it at the dev database.
- WSL2 sits on its own NAT network, so mDNS can only be exercised between processes inside WSL.
  Behavior on the household LAN (other devices resolving `.local` names) has to be checked on the
  real machines.

### Writing a test

- Build the fixture from the reported case, not from the fix, because a test shaped like the fix
  asserts the line just written and passes even when the fix is incomplete.
- Derive the test list from intent and the domain model as well as the code, because code-only tests
  cannot see a behavior that was never coded.
- Assert the behavior, not the wording, because matching UI copy turns every wording edit into a
  failure.
- Assert the consequence rather than an attribute (click the disabled button and check nothing
  happened), because an attribute is a claim about the element, not the action.
- Prove a guard by making the edit it exists to forbid and watching the test fail. A test that passes
  either way usually means something else owns the behavior.
- When a new test fails, check its premise before changing the code, because a test written from a
  description often encodes the wrong assumption.
- When a change alters a precondition, re-check that existing fixtures still meet it, because a fixture
  can keep passing while no longer reaching the branch it was built for.
- A timing change (longer timeout, fewer workers) changes a race's probability, not its cause, so look
  for the rule the two sides disagree on first.

## What Belongs Here

An entry earns its place if it would change what someone does on a different task. The story of how a
mistake happened does not belong, and neither does a lesson from a single incident: ask before
recording a one-off correction, since only something that repeats has shown it generalizes. A fact about
one component goes in a comment at that site. System behavior goes in the topic docs.
