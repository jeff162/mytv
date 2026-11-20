# Sharing design

The records MyTV keeps of who recommended a show and what was sent or received, and the questions not
yet settled about them. The share tables grew one feature at a time, and the aim is that each has a
stated purpose and is shown, synced or dropped accordingly. The same UI goes into both clients; any
difference needs a reason. How the built parts work, including reviews and the "Recommended by" field,
is under _Sharing & Import Bundles_ in [architecture.md](../architecture.md#sharing--import-bundles).

## The records today

- **`received_recommendations`** ("this friend sent me this show"). Written by every share-code import,
  in both clients, and by household inbox accept, and synced as the `received` entity. The import preview uses it to say which shows
  this friend sent before (see _Importing a share code_ in [architecture.md](../architecture.md)). Rows
  from before schema 22 whose contact was already gone have no friend profile id and never match. The
  `contactId` column is kept for the schema but nothing matches on it.
- **`recommenders`** ("this person recommended this show or recommendation"). Set in the "Recommended
  by" field, written for the sender by share-code import and household inbox accept, and copied to the
  new show by Accept, in both clients. Shown on Recs cards and in the Notes dialog. Synced as the `recommender` entity and carried in backups (see _Recommenders_ in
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

## Questions to settle

- **Received record:** worth showing beyond the import preview, for example on a card ("Alice sent this
  before") or per friend in Friend Network? Should the dead rows with no friend profile id be deleted?
- **Sent record:** the Tag Friends summary says "2 of 5 already sent to Alice" but not which two.
  Marks on each show ("sent to Alice, Bob") would say, and a "shared with N people" badge on show
  tiles could too, though it might be visual noise. Both read the existing rows. Reconsider once the
  summary line has been in use.
- **Cleanup:** once the received record is settled, the same migration can drop or repair what is not
  kept, so no runtime code has to work around bad rows.
