# UI Patterns

This document records the UI patterns MyTV should follow to maintain visual and interaction consistency across the application.

## General Principles

- **Maintainability over Cleverness:** Favor simple, readable implementations over overly abstract solutions.
- **Compact Layouts:** Utilize mobile-first Tailwind design (`sm:`, `md:`). Avoid fixed `px` widths where possible; use responsive wrappers like `w-full max-w-lg`.
- **"Title" where both kinds can appear:** a screen that can hold shows and movies says "title" (Add Title, Select Titles), and one that only ever holds shows says "show" (Library Watching and Suspended, Watch Now's Available and Caught Up tabs), so the copy never calls a movie a show.
- **Styling and motion:** New components use **Tailwind CSS 4** utility classes and **Motion** (`motion/react`) for layout transitions, so the web client keeps one styling approach and one animation library.

## Page Structure

- Due to the fixed bottom navigation, most main scrollable views MUST include bottom padding (e.g., `pb-24`) to ensure content isn't obscured.

### Show card actions

The Watch Now and Library cards reach the same two dialogs the same way, in both clients, so a habit learned on one works on the other. A movie card on Watch Now follows the same layout:

- **Its availability line takes the progress line's place** and lists every provider by kind, with the JustWatch credit and Add as source on a service that is not yet a source.
- **The Notes dialog also holds the movie's Delete**, since Watch Now cards have no delete rail and adding one only for movies would make the two kinds of card differ.
- **Watched opens the archive dialog**, which moves the movie to the Library archive.

On Watch Now's Caught Up tab a show card's wide button is what there is to do instead of Watched: Archive
for an ended show, There's More for one with nothing known to have aired, and otherwise a disabled Caught
Up. Available keeps the disabled Caught Up for all of them, because a card held there changes under a
finger still tapping Watched. A caught-up card always names the last episode watched.

- **The progress line opens Update Progress on both cards**, because it is the larger target. A quiet
  line naming the unwatched specials ("2 specials") opens it at Specials, since that is where they are
  marked or skipped.
- **The Watch Now pencil opens the Notes dialog**, because the Watched button leaves no room for an action row on that card.
- **An unwatched movie's Library card** has the same availability line, and Watched in place of Start
  Watching. It has no Archive link, which would open the same dialog.
- **The Library card keeps Notes in its action row** rather than adding a pencil, because the row has room and a pencil would duplicate it.

### Lists hold still during a visit

On Watch Now and Library, acting on a card does not move or remove it, so the user can act on it again
(mark two episodes watched) without hunting for it. The rules that group and sort titles apply when a
visit starts, and the layout is then held, in both clients:

- **A visit starts** when the page is opened (a tab switch, a reload, a pull to refresh), when
  the profile changes, and when the user changes what the page lists (a Watch Now tab, a Library
  state, the page filter, the search, the sort), because those ask for a different list.
- **What the user changes about the list starts it at the top** (`useScrollToTop`, Flutter's `ScrollToTop`),
  since the old scroll position means nothing in the new list and can leave its start under a pinned
  header. A pull to refresh is not one of these: its second visit starts when the sync ends, by which time
  the user may have scrolled.
- **A held card shows its title's current state.** An action that no longer applies is disabled or
  replaced by what happened (Caught Up, Want to Watch, Watching, Dismissed, Archived); on Library an archived card
  offers Unarchive whichever state is open.
- **Deleted titles leave and new ones are placed by the rules**, without reordering the rest. Anything
  else a sync changes updates in place.

`holdLayout` (`src/lib/heldLayout.ts`, `clients/flutter/lib/src/shows/held_layout.dart`) is the rule; a
page uses it through `useHeldLayout` or `HeldLayoutBuilder`.

### Search and sort

Watch Now and Library have a search box and a sort under their header, in both clients, with the same
rules (`src/lib/listControls.ts`, `clients/flutter/lib/src/shows/list_controls.dart`, held together by
`test/fixtures/list-controls.json`).

- **Search narrows the list as the user types.** On Watch Now it narrows the open tab, and the text stays
  when the tab changes. On Library it covers every state, whichever is open,
  because it answers "where is that show?". The state filter and the sort are hidden meanwhile, having nothing to act on. The page filter still applies, and an empty result says so when it is on,
  with Clear Filter. A search is not remembered: leaving the page clears it, so a list is never
  short for a reason the user has forgotten.
- **Each list has its own sort**, remembered on the device: Watch Now's Available and Caught Up, and each of
  Library's states. The first choice is the list's usual order. Caught Up, Suspended and Archive are in
  groups only in that order; any other is one list, since the order would otherwise start over in each
  group. New Releases and Movies keep their own order.
- **The letter strip** shows down the right edge of a long list sorted by title. A tap or drag jumps to
  the first title of a letter. It is drawn outside the scroll view, so a drag on it is not a pull to
  refresh or a page swipe.

## Modals & Overlays

- **Scroll Constraints:** To avoid double scrollbars and "hidden" buttons on smaller screens, modals should use `max-h-[85vh]` and `flex flex-col overflow-hidden` on the modal root. The inner content should be wrapped in a `flex-1 overflow-y-auto min-h-0` container. On the web, `Dialog` (`src/components/Dialog.tsx`) is that shell, with the backdrop and the opening animation; it renders inside `AnimatePresence` for its exit animation. Its panel does not clip, so a list opening from the footer (the service picker in Update Progress) can extend past it. A dialog whose body keeps its own scrolling parts, such as Share's list under its tabs, turns the body's scrolling off (`bodyScrolls={false}`). Full-screen pages (Sources, Manage Data) are not dialogs and keep their own root.
- **Panel top bar:** A panel that can scroll has a top bar that stays put, in both clients: X at the left, the title, and its actions at the right, because a Save that has scrolled out of sight is easily forgotten. The web's `Dialog` draws it when given `onClose`; Flutter's is `PanelDialog` (`clients/flutter/lib/src/theme/panel_dialog.dart`).
  - Save is an icon (`DialogSaveButton`, `PanelSaveButton`), grey until something has changed. An action that does more than save keeps its words: Archive in the top bar, and Add Title's choices in a pinned footer.
  - With unsaved changes, a tap outside does nothing, and X (and the back gesture in Flutter) asks "Discard changes?". With none, either closes the panel at once. Put `unsaved` on any panel that holds edits until Save. Share ignores a tap outside always, since its selection is not an edit to save but is still work to redo.
  - A small form or confirmation that fits on the screen, such as the profile editor, has Cancel and Save at the bottom instead, and no X.
- **Search Suggestions:** If an input has a dropdown that hides on blur (like TMDB search), attach `onMouseDown={(e) => e.preventDefault()}` to the dropdown container. This prevents the input's blur event from firing and hiding the suggestions before a click registers.

### Pages over the home screen (Flutter)

A Flutter page or dialog pushed over the home screen does not rebuild when the home screen's state changes: it keeps the values it was given when it opened, so a list, a busy flag or a spinner on it goes stale. Open such pages with `_pushLivePage` in `main.dart`, which rebuilds the page from the current snapshot and state after every home-screen rebuild. A tab widget therefore takes an `onOpen…` callback rather than pushing the page itself. Local Configuration, Manage Data and Sources follow this. The page covers the home screen's sync banner, so `_pushLivePage` shows the same banner above it.

## Transience and Feedback

- Tag, status, and state indicators share uniform, subtle color treatments (e.g., `bg-green-100 text-green-700` for watching). Use these visual cues consistently across all UI elements.
- Always use `lucide-react` for iconography. Keep stroke widths and sizing consistent (typically size 16-20 for inline actions).

### Steps that need the server

An action that only works with the server answering now (a household send, making or importing a share
code on the web, a backup import or export, a household-sources switch) should not be set up offline
only to be refused at the end. When the step opens, check the server again rather than trusting the
remembered state, and while it cannot be reached show "You need to be connected to MyTV to …" with
Retry in place of the step's choices. While the server is remembered as reachable, show the step at
once and run the check behind it. The web's `NeedsServer` (and `OfflineNote` for a form that still
partly works offline, such as Import, where a friend invite needs no server) does this; in Flutter the
Share sheet's Household tab does it through `recheckHousehold`. Adding a show or recommendation by
hand is never blocked: only the search that helps fill it in needs a connection.

### Undo toasts

One-click destructive-ish actions (mark watched, accept recommendation, …) should show an undo toast rather than a confirmation dialog. The action commits immediately so the UI stays snappy, and `toast.undo(message, onUndo)` (defined in `src/lib/ToastContext.tsx`) gives the user 5 seconds to walk it back.

Pattern, distilled from `WatchNow` and `RecList`:

1. Snapshot whatever state the action mutates (the previous progress, the rec object) **before** firing the action.
2. Call the optimistic mutation.
3. Call `toast.undo("Did the thing: …", () => revertUsing(snapshot))`.

Multiple undo toasts stack. When the user undoes one, the timers on the rest are reset to a full 5 seconds — when someone is in "wait, undo that" mode they often have more than one click to walk back, and we don't want toasts vanishing mid-scan. The `onUndo` callback is invoked only on Undo click; the X button silently dismisses.

Don't pile undo toasts onto operations that can't be cleanly reversed — e.g. the inbox-bundle accept that imports many shows server-side. For those, keep a confirm dialog or skip undo entirely.

### Loading indicators

A spinner that appears and vanishes within a moment reads as a flash, the same as the jump it was meant to hide. This applies to both clients, so a loading indicator:

1. Waits a short delay before appearing, so a quick load never shows it.
2. Once shown, stays up for a minimum time, so it reads as deliberate.
3. Leaves the current screen in place while waiting, rather than switching to a different screen based on data from before the load.

Flutter's `ReloadSpinnerTiming` (`clients/flutter/lib/src/home/reload_spinner_timing.dart`) is the reference, with its delay and minimum as defaults. The web client's spinners predate this rule, so check them against it when you next touch one.

### Two-tap confirm for destructive actions

When a destructive action must happen in-place (no toast, e.g. inside a dense grid), follow the two-tap pattern used for source delete and source suspend:

1. First tap shows a confirm state: red background for delete, amber ring + "Tap again" label for suspend.
2. A `setTimeout` clears the confirm state after `~3s` if the user walks away.
3. Second tap inside the window actually performs the action.

On the web, `useTapTwice` (`src/lib/useTapTwice.ts`) holds the confirm state and its timer, and `TapTwiceDeleteButton` (`src/components/TapTwiceDeleteButton.tsx`) is the shared trash button built on it; a different shape, such as the Library card's delete rail or a labelled button in a dialog, uses the hook directly. The Sources page (`src/components/SourceManager.tsx`) keeps its own `confirmingFooId: string | null` per kind, because arming delete or suspend on a tile cancels the other. In Flutter, `TapTwiceDeleteButton` (`clients/flutter/lib/src/theme/tap_twice_delete_button.dart`) is the shared trash button. The Sources page (`clients/flutter/lib/src/sources/sources_page.dart`) keeps its own, because its delete and suspend confirmations share one state, so arming one cancels the other.

### Tile-grid select / deselect

When presenting a fixed-ish set of options that the user adds/removes/toggles (the unified Sources page is the reference), prefer one tile per option in a `grid grid-cols-2 gap-3` over separate "selected" and "available" lists.

Visual states differentiate by border + accent rather than by section:

- **Selected/active**: emerald border, emerald dot top-left, full-color icon.
- **Suspended/disabled**: muted background, opacity-60, neutral border.
- **Available** (in catalog but not added): neutral border + small `Plus` glyph top-left.

Tap on the tile body toggles primary state. Secondary actions (delete, etc.) overlay the tile in a corner as a real `<button>` with `e.stopPropagation()` so tile-tap and corner-tap don't fight. **The outer tile must be a `<div role="button" tabIndex={0}>` with `onKeyDown` for Enter/Space**, not a `<button>` — nesting buttons is invalid HTML and triggers React hydration warnings.

Sort offers two modes: in-use grouping (active → suspended → available, alpha within each group) or flat alpha. Default to in-use; expose a small toggle pill in the header.

## Build constants

Don't hardcode version or repo URLs in JSX. Use the build-time constants `__APP_VERSION__` and `__APP_REPO_URL__` declared in `src/vite-env.d.ts` and sourced from `package.json` via `vite.config.ts`'s `define` block. See `docs/architecture.md` → "Build-time constants" for the full add-a-new-one ritual and the release-pipeline coupling.
