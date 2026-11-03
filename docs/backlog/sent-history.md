# Sent history ("already sent to whom")

Sharing is meant to remember which shows went to which person, so the same recommendation is not sent to
someone twice. Neither share path does this today, and nothing in the UI shows who has already been sent
what, so the user has to remember.

## What is recorded today

- Household sends create an inbox entry for each recipient (`pending_recommendations`: sender, recipient,
  show ids, date, status), so the server knows who got what, but nothing on the sender's side reads it,
  and sending again creates a second entry.
- Friends shares (encrypted codes) record "Tag Friends" choices in `sent_recommendations`. The web picker
  once hid shows already sent to the selected friends; that filter was removed when friend picking moved
  after show picking, so the tags are now written and never read. `GET /api/share/sent` could not find
  them anyway: it looks rows up by recommendation id, while the share route stores show ids.
- On the receiving side, importing a code records each show in `received_recommendations` (by the
  friend's profile id), in both clients, and the import preview uses it to say which shows this friend
  sent before. It syncs between devices. That is the recipient's record, not the sender's; see
  [share-records.md](share-records.md) for what else is open about it.
- Flutter leaves out the web's optional "Tag Friends" step until this is designed, because it exists to
  feed sent history.

## Direction so far

No sent history on the Library page. It belongs in the Share flow, which opens from both Library and Recs,
possibly as an extra screen after recipients are chosen that appears only when some of them already
received some of the selected shows.

## Still to decide

- That screen's shape. Per-show indicators ("sent to Alice, Bob") are more transparent; a single summary
  line ("12 of the selected shows already went to everyone you picked") is cheaper and less cluttered.
  Could do both.
- One record shared by both paths, and how Flutter stores and syncs it (the Friends path works offline).
- Sent versus accepted. Household recommendations already have a `status` (pending / accepted /
  declined) that could be shown. Friend shares get no acknowledgement, so "sent" is the only level
  available there.
- Re-sending on purpose. Sometimes you want to nudge someone with the same show again, so the user needs
  a way past the warning or filter.
- Step order. An earlier idea was to pick recipients first, so the show list could hide shows already
  sent to everyone selected. The current flow picks shows first, which is why the direction above adds a
  screen after recipients instead.

## Maybe later

A "shared with N people" badge on show tiles. It might be visual noise; reconsider once sent history is
visible in the share flow and it is clearer whether the count is useful.
