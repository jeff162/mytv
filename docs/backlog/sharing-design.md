# Sharing design

How MyTV records who recommended a show, what you thought of it, and what you sent or received. This
covers the review on a show, the recommender list, and the server's share tables, which grew one feature
at a time and are mostly written but never read. The aim is that each record has a stated purpose and is
shown, synced or dropped accordingly. The same UI goes into both clients; any difference needs a reason.

Planned work is under _Reviews and recommenders_; questions not yet settled are at the end.

## The records today

- **`received_recommendations`** ("this friend sent me this show"). Written by every share-code import,
  in both clients, and by household inbox accept, and synced as the `received` entity. The import preview uses it to say which shows
  this friend sent before (see _Importing a share code_ in [architecture.md](../architecture.md)). Rows
  from before schema 22 whose contact was already gone have no friend profile id and never match. The
  `contactId` column is kept for the schema but nothing matches on it.
- **`recommenders`** ("this person recommended this show or recommendation"). Set in the "Recommended
  by" field (see _Where recommenders are set_), written for the sender by share-code import and
  household inbox accept, and copied to the new show by Accept, in both clients. Shown on Recs cards and
  in the Notes dialog. Synced as the `recommender` entity and carried in backups (see _Recommenders_ in
  [architecture.md](../architecture.md)).
- **`sent_recommendations`** ("I sent this friend this show"). Written when a Friends share with
  tagged friends is copied or shared, in both clients, and synced as the `sent` entity. The Tag Friends
  step reads it to say which picked shows a friend already got (see _Avoiding repeat sends_ in
  [architecture.md](../architecture.md)).
- **`pending_recommendations`** (the household inbox). Server only, by design: a send can only arrive
  through the server, so both clients accept or decline there, only while connected. Accept imports
  with the share-code rules (see _Importing a share code_ in [architecture.md](../architecture.md)), so
  its recommendations and receipts are logged for device sync. A receipt from a sender who is not a
  friend has an empty `contactId`. Rows store show ids and read the sender's current shows, so a show
  the sender deleted before the accept is left out. Accept and decline delete the row, and so does
  deleting either profile, so every row is a waiting send; the repeat-send check
  (_Avoiding repeat sends_ in [architecture.md](../architecture.md)) relies on that. A sender's history of household sends ("did
  Alice take it") was given up for this; keeping the rows again would restore it if a use appears.

## Reviews and recommenders

A show's review is a rating out of 3, a "Suggest to others" flag and notes, and who recommended a show
or recommendation is a list of people, each a friend or a name. Before, the only record of who
recommended a show was the "Recommended by …" text Accept wrote into the notes, so a friend could not be
recorded on a show already in the library, Add Show had no recommender, and nothing could be shown or
filtered by it.

What is left to build, in order. Remove a step when it is done.

1. The "Suggest to others" toggle in the share picker.

### The Notes dialog

The former review dialog: its action reads **Notes** on every card and its title is "Notes & Review".
"Review" stops fitting once the dialog is how a recommender is added to a show you are midway through,
and one name for one dialog saves explaining why it has two. It opens from the Library card's action
row, from the pencil on the Watch Now card (see _Card actions_ below), and from Archive. Its fields:

- **Recommended by**: a list of people (see _Where recommenders are set_).
- **Rating out of 3**: 0 unrated, 1 not for me, 2 OK, 3 liked it. Still stars, with a short label
  beside them, so one star does not read as "terrible". Five was too many to choose between. Tapping
  the current rating's star clears it, so a rating added by mistake can be taken back.
- **Suggest to others**: a yes/no flag, separate from the rating, because liking a show and wanting to
  pass it on are different judgements.
- **Notes**: the free text.

Saving does not require a rating, because the dialog is also where notes and a recommender go on a show
you have not finished.

### Card actions

Built in both clients. The Watch Now and Library cards reach the same two dialogs the same way, so a
habit learned on one works on the other.

- **The progress line opens Update Progress on both cards**, because it is the larger target.
- **The Watch Now pencil opens the Notes dialog.** The Watched button leaves no room for an action row
  on that card.
- **The Library card keeps Notes in its action row** rather than adding a pencil, because the row has
  room and a pencil would duplicate it.

Movie cards follow the same layout (see [movies.md](movies.md#cards)).

### Where recommenders are set

The same "Recommended by" field, one shared component in each client (`RecommendedByField`), in:

- **Add Show**, with a Notes field beside it, so a show added on a friend's word records who and why
  from the start.
- **Add Recommendation**.
- **The Notes dialog**, for a show already in the library.

Elsewhere: **Accept** carries the recommendation's recommenders to the new show and its notes to the
show's notes, and Undo puts both back. **Share-code import and household inbox accept** record the
sender.

How the field behaves, given that friends often share a first name ("Dave"):

- **Typing lists every friend whose name matches, and "Use … as text".** An entry links to a friend
  only when the user picks one, so a name is never guessed into the wrong friend.
- **Every mistake can be undone from the entry.** A text entry offers "Link to a friend…" and "Add as
  friend" (a name-only friend, which needs no share code and works offline); a linked entry offers
  "Unlink from friend"; any entry can be removed, which never touches the friend.
- **Adding a friend whose name is text on other shows offers those shows**, from the field or from
  Friend Network: "Is this Uncle Bob?" with each show ticked, and Clear all / Mark all. Linking all of
  them is the usual answer, so they start ticked; the list is there for the other Dave. This also
  relinks a friend deleted and added again, whose old entries were kept as text.

### What is shared

Shares carry neither the rating nor "Suggest to others". Both are the sender's own judgement and stay in
their profile; a friend receives the show, as today.

### Suggest to others

For now it filters the show picker when sending a recommendation (Share, Friends): a toggle shows only
shows marked "Suggest to others". The toggle starts on when at least one show is marked and is hidden
when none is, so the picker never opens empty.

The same fields also drive the page filter planned in [page-filter.md](page-filter.md) ("I suggest",
"Liked", "Recommended by Sid"). Nothing extra needs storing for that.

### Data

- **`shows.rating`** holds 0–3, or null; 0 and null both read as unrated. The server refuses any other
  value from every entry point (routes, sync push and backup import), so no client can store a rating
  the UI cannot show.
- **`shows.suggestToOthers`**, a boolean, synced like the other show fields.
- **Recommenders are rows** (`recommenders`), one per show or recommendation and person, described
  under _Recommenders_ in [architecture.md](../architecture.md), including how the recommenders once
  kept as text were converted.

## Questions to settle

- **Received record:** worth showing beyond the import preview, for example on a card ("Alice sent this
  before") or per friend in Friend Network? Should the dead rows with no friend profile id be deleted?
- **Sent record:** the Tag Friends summary says "2 of 5 already sent to Alice" but not which two.
  Marks on each show ("sent to Alice, Bob") would say, and a "shared with N people" badge on show
  tiles could too, though it might be visual noise. Both read the existing rows. Reconsider once the
  summary line has been in use.
- **Cleanup:** once the received record is settled, the same migration can drop or repair what is not
  kept, so no runtime code has to work around bad rows.
