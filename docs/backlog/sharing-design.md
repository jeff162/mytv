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
- **`recommendation_recommenders`** and **`show_recommenders`** ("who recommended this recommendation or
  show"). Written by the server's share-code import (when a show is new, or already a recommendation or
  library show) and by household inbox accept when the sender is one of the profile's friends. Nothing
  reads them except backups, Flutter neither writes nor syncs them, and only deleting the profile removes
  rows; deleting the recommendation, show or contact does not, so they collect orphans. Rows from older inbox accepts
  hold the sender's profile id in `contactId`, so they point at no contact. Accepting a
  recommendation does not carry its links over to the new show.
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
- **`recommendations.recommender`** is free text. Friend name suggestions split it on commas, which
  suggests it once held several names; today one import writes one name.

## Reviews and recommenders

A show's review is a 1–5 star rating and one free-text box, and the only record of who recommended a show
is the "Recommended by …" text Accept writes into that box. That leaves gaps:

- Nothing records that a friend recommended a show already in the library. Today the only way is to
  delete the show and accept the recommendation.
- Add Show has no "Recommended by" or notes, and a name typed in Add Recommendation that is not a friend
  stays plain text. Neither can add the friend.
- The recommender is buried in free text, so nothing can be shown or filtered by it.
- Five stars is more precision than the rating is used for.

The work is planned in this order, each step usable before the next starts. Remove a step when it is
done.

1. The rating out of 3 and "Suggest to others": the show fields, their migration, server validation,
   the backup format step, and the Notes dialog's rating and flag.
2. Recommender rows, data only: the table, its sync entity, backups, the migration from today's
   records, and share-code import and household inbox accept writing them.
3. The shared "Recommended by" component in the Notes dialog, Add Show, Add Recommendation and Accept.
4. The "Suggest to others" toggle in the share picker.

### The Notes dialog

The former review dialog: its action reads **Notes** on every card and its title is "Notes & Review".
"Review" stops fitting once the dialog is how a recommender is added to a show you are midway through,
and one name for one dialog saves explaining why it has two. It opens from the Library card's action
row, from the pencil on the Watch Now card (see _Card actions_ below), and from Archive. Its fields
are still the 5-star rating and one text box; the planned fields are:

- **Recommended by**: a list of people. Each entry is picked from friends' names as you type, or typed
  in as any text. Text that is not a friend's name offers to add them as one (a name-only friend, which
  needs no share code and works offline); declining keeps the entry as text. Removing an entry removes
  only the link, never the friend.
- **Rating out of 3**: 0 unrated, 1 not for me, 2 OK, 3 liked it. Still stars, with a short label
  beside them, so one star does not read as "terrible". Five was too many to choose between.
- **Suggest to others**: a yes/no flag, separate from the rating, because liking a show and wanting to
  pass it on are different judgements.
- **Notes**: the free text, without "Recommended by" in it.

Saving no longer requires a rating, because the dialog is now also how a recommender is added to a show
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

The same "Recommended by" field, as one shared component in each client:

- **Add Show**, with a Notes field beside it, so a show added on a friend's word records who and why
  from the start.
- **Add Recommendation**, whose free-text recommender becomes this list.
- **The Notes dialog**, for a show already in the library.
- **Accept** carries the recommendation's recommenders to the new show, and its notes to the show's
  notes, instead of writing "Recommended by …" into them.
- **Share-code import and household inbox accept** record the sender, as the server already tries to.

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

- **`shows.rating`** holds 0–3. The server refuses a value outside that range from every entry point
  (routes and sync push), so no client can store a rating the UI cannot show.
- **`shows.suggestToOthers`**, a boolean, synced like the other show fields.
- **Recommenders are rows, one per show and person**: show id, friend (contact) id when the person is a
  friend, and the name as text. Rows rather than a list field on the show, because two devices adding
  different recommenders then both keep theirs (a list field would lose one), and deleting a friend
  can clear the link and keep the name in one statement. They sync as their own entity, are included in
  backups, and are deleted with their show. This replaces `show_recommenders`.
- **A recommendation's recommenders** use the same shape. They replace `recommendation_recommenders`
  and the free-text `recommendations.recommender`.
- **One table for both**, with a parent kind (show or recommendation) and parent id, synced as one
  entity. Accept then copies rows from the recommendation to the new show, and sync and backups handle
  one shape rather than two.
- **A row's id is derived, not random**: from the parent, plus the friend's id, or the name lowercased
  when the person is not a friend. Two devices that both add Alice to a show then make the same row
  rather than two.
- **A row linked to a friend shows the friend's current name**, so renaming a friend renames them on
  every show. The stored name is shown only once the link is cleared, for example when the friend is
  deleted.

### Migration

A one-time migration on the server and in Flutter's local database. The app is in testing, so nothing
carries code for older installs beyond this.

- Ratings map 1–2 to 1, 3 to 2, and 4–5 to 3.
- Comments that start with the text Accept writes ("Recommended by NAME", optionally followed by the
  quoted notes) become a recommender row, matched to a friend by name where one matches, and the text
  is removed from the notes. Anything else in the notes is left alone.
- `recommendations.recommender` becomes one recommender row per comma-separated name, matched to a
  friend by name where one matches, and the column is dropped.
- Existing `show_recommenders` and `recommendation_recommenders` rows that still point at a show and a
  contact move to the new rows. The rest (orphans, and rows holding a profile id in `contactId`) are
  dropped.
- Backups: bump `BACKUP_FORMAT_VERSION`, with a step in `BACKUP_FORMAT_UPGRADES` (and Flutter's restore)
  applying the same mapping to older backups.

## Questions to settle

- **Received record:** worth showing beyond the import preview, for example on a card ("Alice sent this
  before") or per friend in Friend Network? Should the dead rows with no friend profile id be deleted?
- **Sent record:** the Tag Friends summary says "2 of 5 already sent to Alice" but not which two.
  Marks on each show ("sent to Alice, Bob") would say, and a "shared with N people" badge on show
  tiles could too, though it might be visual noise. Both read the existing rows. Reconsider once the
  summary line has been in use.
- **Cleanup:** once the received record is settled, the same migration can drop or repair what is not
  kept, so no runtime code has to work around bad rows.
