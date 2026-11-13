# Share records: what to keep, show and clean up

The server keeps several tables about who sent or recommended what. They grew one feature at a time, and
most are written but never read. Before building more on them (sent history, the Flutter household inbox,
"recommended by" on cards), decide what each one is for, then show it, sync it or drop it.

## What exists today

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

## Questions to settle

- **Recommender links:** is "Sally and Peter both recommended this" worth showing on a card or a library
  show? Accept already writes "Recommended by …" into the new show's comments. If yes, define the rows
  (contact or friend profile id, like the received record), sync them, and remove them with what they
  point at. If no, stop writing them and drop the tables.
- **Received record:** worth showing beyond the import preview, for example on a card ("Alice sent this
  before") or per friend in Friend Network? Should the dead rows with no friend profile id be deleted?
- **Sent record:** the Tag Friends summary says "2 of 5 already sent to Alice" but not which two.
  Marks on each show ("sent to Alice, Bob") would say, and a "shared with N people" badge on show
  tiles could too, though it might be visual noise. Both read the existing rows. Reconsider once the
  summary line has been in use.
- **Cleanup:** once purposes are settled, one migration can drop or repair what is not kept, so no
  runtime code has to work around bad rows.
