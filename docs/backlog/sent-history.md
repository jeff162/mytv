# Avoiding repeat sends

The goal is narrow: don't send someone a share that holds nothing new for them. One or two repeats in
a share are fine. A share where every show is a repeat is the problem, because the recipient opens it
and gets nothing useful. The receiving side already skips duplicates when it imports or accepts (see
_Importing a share code_ in [architecture.md](../architecture.md)), so the risk is wasted attention,
not bad data. That is why this design warns or filters at send time but keeps no fuller "sent history"
(per-show badges, sent-versus-accepted status, a history page).

The two share paths solve this differently, because the server knows a household member's lists but
nothing about a friend's.

## Household: check what the recipient already has

A recipient "already has" a show when it is in their library (archived shows included), in their
recommendations, or in a household send still waiting in their inbox. Matching follows
`findExistingMatch` (`server/services/shareImport.ts`), which accept already uses to skip duplicates,
with waiting inbox sends added, so the sender's marks and the recipient's skips agree.

- **Marks in the show list.** Once recipients are picked, each show a picked recipient already has is
  marked ("Alice has this"). Shows are picked first, so the marks follow the recipient pills as they
  change rather than hiding shows. Nothing is hidden, so the order the user picks in does not matter.
- **Filtering on Send.** The server leaves each show out of the send to any recipient who already has
  it, and creates no inbox entry for a recipient left with nothing. The result says who was skipped
  ("Sent to Bob. Alice already has all of these."). This runs on the server because both clients reach
  the same send endpoint.
- **Accept still checks.** The recipient may add a show between the send and the accept, so accept
  keeps skipping what they have.
- **No new record.** The server already holds every household profile's lists and inbox, and the
  Household tab already needs a connection. The check sees only what has synced: a recipient's offline
  changes, or a profile kept only on a device, will not show as marks, and accept catches those.
- **Visibility.** This shows a sender which of their picks are on another household member's lists.
  That is new, but limited to the household and to the shows being sent, and was judged acceptable.

## Friends: a synced sent record

A share code is text the user forwards; the app cannot see who receives it. So the Friends tab gets an
optional friend picker after the shows are picked (the web's Tag Friends step, restyled to match the
Household pills). Skipping it means nothing is checked or recorded. The record is only as accurate as
the user's tagging, and that is accepted: the point is a reminder, not proof.

- **The record.** One row per show, per tagged friend, per send: the sending profile, the friend's
  profile id, the show's TMDB id and title, and the date. It mirrors the received record
  (`received_recommendations`). The friend is identified by their profile id from the contact rather
  than the contact row, because re-adding a friend replaces the contact. The show is identified by
  TMDB id and title rather than a show id, because show ids belong to one profile and vanish when the
  show is deleted, and a share from Recs may not involve a library show. Matching is TMDB id, else
  title ignoring case, as for receipts.
- **Writing it.** The web builds Friends codes on the server, so the server writes the rows. Flutter
  builds codes on the device, offline included, so it writes its rows locally and queues them.
- **Syncing it.** A create-only `sent` entity, applied with insert-or-ignore by id, modeled on
  `received`. Every device and the web see the same sends. Rows are only ever added; deleting the
  profile removes them. Profile backups carry them, as they carry receipts.
- **What the user sees.** One summary line per tagged friend, not marks on each show. Some repeats:
  "2 of 5 already sent to Alice", for information only. All repeats: a warning ("Alice already got all
  of these from you") with Send anyway, because re-sending on purpose is sometimes a deliberate nudge.

## What this replaces

`sent_recommendations` is dropped. It is written by the web's Tag Friends step but never read, and
`GET /api/share/sent` looks its rows up by recommendation id while the share route stores show ids.
There is no data worth keeping (see the pre-release note in
[collaboration-notes.md](../collaboration-notes.md)), so the schema change drops it and creates the new
table without converting anything.

## Maybe later

Both of these read the Friends sent record, so they need no new data. They were left out to keep the
first version small; reconsider once the summary line is in use and it is clearer whether more detail
helps.

- **Which shows went to whom.** The summary says "2 of 5 already sent to Alice" but not which two. Marks
  on each show ("sent to Alice, Bob") would say.
- **A "shared with N people" badge on show tiles.** It might be visual noise, which is why it waits.

## Details to settle while building

- **When a Friends send counts.** Bundle Ready has a Back arrow that keeps every choice, so a code can
  be built, abandoned and rebuilt. Recording when the code is built is simplest; recording on Copy or
  Share Message matches "sent" more closely. Either way, building the same code twice should not make
  every show look like a repeat of itself.
- **How the Household tab learns the marks.** Likely one server call with the picked shows and
  recipients, repeated when the pills change.
