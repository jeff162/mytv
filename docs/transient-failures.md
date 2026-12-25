# Transient Test Failures

A test that fails now and then, and passes when it's run again, is reporting something real: a bug in the
product, or a test that depends on something it doesn't control. Running it again until it passes hides which.

## When a run fails

1. **Save the evidence before running anything again.** Keep the whole output, not the last lines, along with
   any screenshots and traces. The next run often overwrites them. A CI run keeps its own log, so read that one.
2. **Compare it with the known failures**, by symptom and not by the test's name. One cause can break several
   unrelated tests.
3. **Find the cause, not just the trigger.** "The port was taken" is a trigger. Ask why it was taken, and whether
   that could happen to a user. "Unrelated to my change" says nothing about whether it matters.
4. **Reproduce it if you can**, or at least show that the suspected mechanism really happens.
5. **Fix the cause. If it can't be found yet, open an entry**, so the next failure explains itself.

**Don't make it rarer and call it fixed.** Retries, longer timeouts and fewer parallel tests change how often it
fails, not why.

Running it again is fine once the evidence is saved. A pass tells you that it's intermittent, and nothing else.

## Opening an entry

Failures that aren't settled yet are listed under [Open entries](#open-entries). Each one needs:

- **The symptom:** the test, the message, and how often it fails under what conditions (alone, in the full suite,
  only in CI).
- **The leading theory, and the alternatives** it has to beat. Include what was ruled out and why.
- **Diagnostics added to the test or the code** that tell the theories apart, such as an assertion that prints the
  state or a log line naming the path taken. Say what each possible result would mean.
- **When it was last seen.** Without a date, nobody can tell a live failure from one that something else fixed.

When it fails again, record what the diagnostics showed and update the date. If the theory was wrong, replace it
and add new diagnostics.

```markdown
### 1. What goes wrong, in a few words

**Status:** under investigation, or fixed on <date>. **Last seen:** <date>. **Remove after:** <date, once fixed>

- **Symptom:**
- **Theory:**
- **Ruled out:**
- **What the next failure will show:**
```

## Closing an entry

- **Reproduced, then fixed:** delete the entry.
- **Fixed but never reproduced:** set a date to remove it, far enough out that the failure would almost certainly
  have come back by then. If it does come back, update the entry and move the date.
- **Before deleting it**, move anything worth keeping, such as a rule or a fact about the system, to the document
  that covers that subject. Remove diagnostics that no longer help.

## Open entries

This file stays when the list is empty, because it also holds the instructions.

### 1. A server refuses to start because its lock port is taken

**Status:** fixed on 2026-12-25. **Last seen:** 2026-12-25. **Remove after:** 2027-01-08

- **Symptom:** a test that starts a server fails with "Port N, which MyTV uses to lock the ..., is held by
  another program". Seen in `caddy.test.ts` in a full local run and `serverStart.test.ts` in CI. The
  local one passed when run again.
- **Cause:** lock ports came from a range that systems also use for temporary connections. A port used for a
  connection within the same computer can't be listened on for a while after it closes, and the test suite makes
  hundreds of those. That was reproduced, but what held the port in the failed runs was never seen.
- **Fix:** lock ports now sit below the temporary range (`shared/instanceLock.ts`).
- **What another failure would show:** the message names the port. If it's one of the new lock ports, a program is
  listening there or two tests claimed the same lock, so run `ss -tanp` before anything else. If it's outside
  them, the port was chosen some other way and this fix doesn't cover it.
