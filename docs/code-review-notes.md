# Code Review Notes

Running log of incidental observations surfaced during the
`docs/code-review-2026-05.md` pass. Things worth revisiting but
outside the current item's scope. Each entry is short on purpose:
where, what, why, status.

## ProfileButton.firebaseConfig — possibly dead code

**File:** `src/components/ProfileButton.tsx:14`
**Surfaced during:** item #3 (strict mode), commit `59f6ef1`.

`ProfileButton` was destructuring `firebaseConfig` from `useAuth()`,
but `AuthContextType` never exposed it — `firebaseConfig?.apiKey`
was always evaluating against `undefined`, which means the whole
expression `(!firebaseConfig?.apiKey || serverConfig?.localDbMode)`
always resolved to `true`. The result was assigned to a local
`isLocalMap` variable.

I fixed the destructure (now imports `firebaseConfig` directly from
`src/lib/firebaseConfig`), so the expression now evaluates correctly
in both modes. But `isLocalMap` is computed and then never read in
the rest of the component — possible dead code.

**Status:** deferred. Worth a quick `grep` for `isLocalMap` usage
across the file (and a git-blame to see when it was last meaningful)
before deleting. If genuinely unused, remove. If something downstream
expects it, that's a real conditional-rendering case to recover.
