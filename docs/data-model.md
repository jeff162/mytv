# Data model

What MyTV stores: what a row of each table means, what identifies it, whose it is, and what happens to it
when something it refers to goes. The columns themselves are in `buildBaseSchema`
([database-migrations.ts](../database-migrations.ts)) and `LocalDatabase._createSchema`
(`clients/flutter/lib/src/local/local_database.dart`), and are named here only where their meaning isn't
plain from the name. For how the schema changes between versions, see [Schema
evolution](architecture.md#schema-evolution).

There are two kinds of database. The **server** has one, `mytv.db`, holding every profile on it. Each
**Flutter device** has its own, holding the profiles used on that device. The web app has none
([What is stored where](architecture.md#what-is-stored-where)).

## How the main tables relate

```mermaid
erDiagram
    profiles ||--o{ shows : "tracks"
    profiles ||--o{ recommendations : "holds"
    profiles ||--o{ contacts : "knows"
    profiles ||--o{ sources : "own list"
    titles |o--o{ shows : "describes"
    titles |o--o{ recommendations : "describes"
    shows ||--o{ episode_marks : "exceptions"
    shows ||--o{ recommenders : "suggested by"
    recommendations ||--o{ recommenders : "suggested by"
    contacts |o--o{ recommenders : "is"
    sources |o--o{ sources : "same as, provided by"
```

A few links are not what a reader would expect:

- **A show names its source by name** (`service`), not by id, so moving a profile between its own source list
  and the household's never breaks a show.
- **A friend's `friendProfileId` need not name a profile on this server.** Friends are usually in another
  household.
- **The household source list belongs to no profile.** Its sources have `__household__` as their `profileId`.

**No link is a foreign key.** Sync and restores can store a row before the one it refers to. What has to
follow a delete is done by triggers, so that no path that deletes a row has to remember it, or by the code
that deletes the row, as the tables below say.

## The library

What users see and edit. All of it syncs, and all of it is in backups, though `titles` has no part of its
own there: its details are carried inside the shows and recommendations.

| Table | One row is | Identified by | Goes when |
| --- | --- | --- | --- |
| `profiles` | A viewer | A random id; names can repeat | Deleted in the web app, or taken local by its device |
| `titles` | What TMDB says about a show or movie | Media type and TMDB id | The last show or recommendation using it goes (trigger) |
| `shows` | A title one profile tracks | A random id; one per profile and TMDB title | The user deletes it, or its profile goes |
| `episode_marks` | An episode the show's position is wrong about | Show, season and episode | Its show goes (trigger) |
| `recommendations` | A title one profile may want to watch | A random id; one per profile and TMDB title | Deleted or accepted, or its profile goes |
| `recommenders` | A person who recommended a show or recommendation | Its parent, plus the friend's id or the name | Its parent goes (trigger) |
| `contacts` | A friend of one profile | A random id | The user deletes it, or its profile goes |
| `sources` | A streaming service or channel in one source list | A random id; names are unique in a list | The user deletes it, or its list goes |

### Profiles

Everything in the library except `titles` and the household's sources belongs to one profile.

- **The picture** is `initials` and `color`, which each client draws itself (`src/lib/profileAvatar.ts` and
  Flutter's `profile_avatar.dart`, held together by `test/fixtures/profile-avatar.json`). Null `initials`
  means the name's own, so a rename updates them.
- **The owner** (`ownerKind`, `ownerDeviceId`) is the device that may take the profile off the server, or
  none ([Who a profile belongs to](sync.md#who-a-profile-belongs-to)).
- **`useHouseholdSources`** says which source list the profile uses ([Source
  scoping](architecture.md#source-scoping-per-profile-vs-household)).

### Titles

A title is shared by every profile that has it, and holds its name, poster, air dates, season and episode
totals, and TMDB's details (`tmdbData`), which include where it streams in the watch region and its original
networks. It is a copy of what TMDB says, not anyone's edit ([TMDB data is stored, not looked
up](architecture.md#tmdb-data-is-stored-not-looked-up)).

A show or recommendation entered by hand has no TMDB id and no title row, only its own `title`. Reads join
the two, so read one with `SHOW_SELECT` or `RECOMMENDATION_SELECT` (`server/titles.ts`): selecting from the
table alone misses the details.

### Shows

A show is the primary object: one profile's position in a title (`currentSeason`, `currentEpisode`), what the
profile has decided about it (`status`), and its review: rating, notes (`comments`) and "Suggest to others".

- **`status` holds only what can't be worked out** ([Show status](shows.md#show-status)). Whether the user is
  caught up is worked out from the position and what has aired.
- **`service` is the user's choice**, and a TMDB refresh never changes it. When a show is added, both clients
  suggest it by matching the title's providers and networks against the profile's sources (`suggestServices`
  in `src/lib/sourceGraph.ts`, Flutter's `SourceHelper`). It is filled in only when exactly one source
  matches. With several, the user chooses; with none, TMDB's top provider is shown as a hint and not filled
  in, because it may be a service the user does not have.
- **`progressVersion`** goes up as the position changes, so an edit made from an old position can be told
  ([Versioned edits](sync.md#versioned-edits)).
- **A mark is an exception to the position**, so most shows have none ([Episode
  marks](shows.md#episode-marks)).

### Recommendations and recommenders

A recommendation is added by hand or received from someone. Its `service` is where the recommender watches it,
which says nothing about where this profile can, so neither its card nor Accept reads it as the profile's
([Where a recommendation can be watched](shows.md#where-a-recommendation-can-be-watched)).

Accepting one makes a show and deletes the recommendation. Who recommended it moves to the show, which is why
a recommender's parent is either (`parentKind`, `parentId`). Deleting a friend keeps their name on the rows
that link to them, and renaming one renames those rows, both by trigger
([Recommenders](architecture.md#recommenders)).

### Contacts

A friend is a name and, when they use MyTV, their profile id. Each profile keeps its own friends: one's are
not visible from another, even on the same server. No profile is its own friend. The contact routes refuse
that link, and sync and restores keep such a friend by name alone (`server/friendLink.ts`).

### Sources

A source points at others in its list in two ways:

- **`aliasForSourceId`** ("Same as") is for two names of one service, such as `HBO Max` and `Max`.
- **`providedBySourceId`** ("Provided by") is for a channel that comes with a provider such as DirecTV, Fubo
  or YouTube TV.

Availability follows these links, so suspending a provider also suspends its channels. Deleting one clears the
links to it, and the sources that had them stand on their own.

The household list is deleted when no profile uses it. A profile's own list is kept while it uses the
household's. `detailsVersion`, `availabilityVersion` and `relationshipVersion` let two devices change
different things about a source without a conflict ([Versioned edits](sync.md#versioned-edits)).

## Sharing

[Sharing & Import Bundles](architecture.md#sharing--import-bundles) has the rules. All of these are in a full
backup and none in a backup of one profile.

| Table | One row is | Goes when |
| --- | --- | --- |
| `received_recommendations` | A show a friend or household member sent this profile, whether or not it was added | Its profile goes |
| `sent_recommendations` | A show this profile told MyTV it sent a friend | Its profile goes |
| `pending_recommendations` | A household send waiting in an inbox, with its shows as they were when sent | Accepted or declined, or either profile is deleted (not when one is taken local) |
| `private_profiles` | The identity of a profile kept on a device, so that household sends reach it | Its device deletes it, it joins the server, or the web removes it |
| `private_household_users` | A device's copy of a private profile that uses the household source list | The copy leaves the list, or the registration goes |

- **The received and sent records are history.** They name the friend by profile id and the show by title, not
  by row, because the friend and the show can be deleted while the record still matters. They sync; the other
  three tables are the server's alone.
- **A profile is in `profiles` or `private_profiles`, not both**, under the same id either way. A private
  profile's library is never on the server.

## Sync bookkeeping

What the server keeps to bring devices up to date and settle conflicts. None of it is in a backup, because it
describes this server's dealings with its devices, not the library. [sync.md](sync.md) has the rules.

| Table | One row is | Goes when |
| --- | --- | --- |
| `sync_operations` | One change, in the order the server took it | Every device of the profile has it |
| `sync_devices` | How far one device has got in one profile's log | The device has been away too long |
| `sync_log_floors` | How far a log has been purged | Its profile goes |
| `sync_tombstones` | A deleted row's id, so that an old edit can't bring it back | Its delete is purged from the log; for a combined copy, the copy kept goes |
| `sync_field_edits` | When one field of one row was last edited | Its row or its profile goes |
| `sync_generations` | How many times a profile's data was replaced as a whole | Never |
| `combined_copies` | Two copies of a title the server made into one, as they were | Its profile goes, or Delete All My Data |
| `server_starts` | One run of the server, to tell when the database file was put back from an older copy | Many later runs have been recorded |

The household source list has a log of its own, so `__household__` stands in for a profile id in these tables
too.

A generation outlives its profile because a device can add the profile back under the same id, and a number
that started again would look like a restore.

## The server itself

| Table | One row is |
| --- | --- |
| `instance` | This server: the only row, made when first read |

Its `instanceId` is how devices and backups tell one server from another ([Cross-system backup
warnings](architecture.md#cross-system-backup-warnings)). It also remembers the certificate authority devices
were told to trust, and whether the household looks for new releases and what was last found ([Checking for a
new release](architecture.md#checking-for-a-new-release)).

## On a device

The Flutter app's tables with the server's names mean the same and follow the same triggers.

| Table | How it differs from the server's |
| --- | --- |
| `shows` | Most fields are inside `rawJson` |
| `recommendations` | The same |
| `sources` | Every list the device holds: each profile's own, and one copy of the household's |
| `contacts` | No difference that matters |
| `recommenders` | No difference |
| `episode_marks` | No difference |
| `titles` | No difference; refreshed with the device's own TMDB key |
| `received_recommendations` | No difference that matters |
| `sent_recommendations` | No difference |
| `sync_queue` | Only on a device: changes made here that the server has not taken yet, or that wait for the user to settle a collision |
| `app_settings` | Only on a device: everything else, by key |

- **`rawJson`** holds the row as the server sends it, without the title's details. The columns beside it repeat
  the few fields the device searches or sorts by, so the two are written together.
- **There is no `profiles` table.** The device's profiles are JSON in `app_settings`, along with which one is
  active, the device's own id and name, the server it uses, and how far it has synced.

## Conventions

- **Ids** are random text made by whichever client or server creates the row, so a device can create rows
  offline. A few are derived instead (`recommenders`, `episode_marks`), so that two devices recording the same
  thing make one row.
- **Instants** are integers of UTC epoch milliseconds, and calendar dates are `YYYY-MM-DD` text
  ([Timestamps](sync.md#timestamps)).
- **`updatedAt` decides conflicts**, so storing TMDB's details leaves it alone: a refresh is no user's edit and
  must not beat one.
- **Media type is `tv` or `movie`** and is part of what identifies a title, because TMDB numbers the two
  separately ([What is the same title](shows.md#what-is-the-same-title)).
- **Names are compared** ignoring case and surrounding spaces.
- **Deletes are real.** There is no "deleted" flag to filter out; a tombstone records the delete for sync.

## Adding a table

`server/tests/dataModelDoc.test.ts` fails until a new table is listed above. Decide too:

- **What deletes it.** One keyed by a profile's id goes in `deleteProfileRows`
  (`server/services/profileDeletion.ts`).
- **Whether a full backup carries it** (`FULL_BACKUP_TABLES` in `server/routes/dataIO.ts`).
- **Whether it syncs**, and if so, which actions it takes ([What syncs](sync.md#what-syncs)).
