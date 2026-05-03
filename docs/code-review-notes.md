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

## WatchNow scroll position no longer resets on tab switch

**Files:** `src/components/WatchNow.tsx`, `src/App.tsx:408-421`
**Surfaced during:** item #2 (LibraryContext), commit `efecb7d`.

User-visible regression noticed during the WatchNow migration check:
switching to the Watch Now tab from a scrolled-down Library tab now
lands at the same scroll offset (often near the bottom) instead of at
the top of Watch Now.

Why: the App router mounts/unmounts pages via `AnimatePresence mode="wait"`,
so WatchNow remounts on every tab switch. Pre-migration, WatchNow
rendered a "Loading..." spinner during its private fetch, which made
the page momentarily short — the browser clamped `scrollTop` to fit,
effectively snapping to the top. Post-migration, LibraryContext
already has the data, so WatchNow renders at full height from the
first paint and the document's existing scrollTop carries through.

**Status:** deferred. Cleanest fix is a one-line `useEffect(() =>
window.scrollTo(0, 0), [])` either in App.tsx (when `activeTab`
changes — applies to all tabs) or in each page component. Worth
deciding the policy across all four tabs (Watch Now, Library,
Recommendations, Settings) before adding, since it's a routing-layer
UX choice, not a per-page concern.

## ShowList not yet migrated → mutations don't reflect on Watch Now

**Files:** `src/components/ShowList.tsx`
**Surfaced during:** item #2 (LibraryContext), commit `efecb7d`.

Expected interim state, logged so it doesn't get re-reported. Until
ShowList is migrated to LibraryContext (next planned commit), shows
deleted/updated on the Library page will not reflect on Watch Now
without a hard refresh — ShowList still calls `api.deleteShow` /
`api.updateShow` directly, bypassing the context's optimistic
update. WatchNow reads from context, which has stale state.

**Status:** resolves automatically when ShowList migrates. No action
needed.

## AuthContext profiles fallback narrower than before

**Files:** `src/lib/AuthContext.tsx`
**Surfaced during:** item #5 (AuthContext → api.ts), commit landing
this note.

Pre-migration, `fetchProfiles` wrapped its fetch in a try/catch that
fell back to a private `mytv_profiles_cache` localStorage entry on
**any** failure (timeout, 500, parse error, etc.). The migrated code
goes through `api.getProfiles()`, which uses the shared
`mytv_fallback_/api/profiles` cache — but that cache only kicks in
when `navigator.onLine === false` or when the server returns a 504
(Workbox offline shim). On other server errors (5xx, parse failure,
etc.) the call throws and AuthContext sets `profiles = []`.

The user-visible difference is rare: it shows up only when the
server is reachable but failing, which on a household LAN basically
never happens. Worth knowing if it does come up — the previous
behavior was "show stale profiles until things stabilize," the new
behavior is "show empty until server recovers."

**Status:** deferred. Could be reintroduced cleanly via a
`fetchWithAuth` option (e.g., `cacheOnError: true`) if it turns
out to matter; not load-bearing today.
