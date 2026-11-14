# Page filter

One filter, set from the page header, that narrows Watch Now, the Library and Recs to the shows that
match. It answers questions the lists cannot today: "what did Sid recommend", "what did I like", "what
would I pass on", and once [movies](movies.md) exist, "only movies".

It depends on [Reviews and recommenders](sharing-design.md#reviews-and-recommenders), which adds the
recommender rows, the 3-point rating and "Suggest to others" that most of its groups read. It is built
after that and before movies, which add the Type group.

## Groups

The criteria are independent of each other, so each is its own group. Choices within a group widen the
list (Sid _or_ Alex); groups narrow each other (recommended by Sid _and_ liked).

| Group | Choices | Applies to |
| --- | --- | --- |
| Recommended by | one or more people: friends, and recommender names kept as text | Watch Now, Library, Recs |
| Rating | Liked, OK, Not for me, Unrated | Watch Now, Library |
| Suggest to others | on | Watch Now, Library |
| Type | TV, Movies, Both | Library Archive, Recs |

A group that does not apply to a page is hidden in the sheet there and ignored, but keeps its setting
for the pages it does apply to. Recommendations have no rating or "Suggest to others", so Recs sees only
Recommended by and Type. Type is left off Watch Now, which has its own Shows | Movies selector, and off
Library Active and Suspended, which hold only shows (see [movies.md](movies.md#where-movies-live)).

Ratings are mostly set when a show is archived, so a rating filter on Watch Now usually matches little.
That is acceptable because the empty state says why (below), and it keeps one filter rather than one per
page.

The Library's existing new-episodes filter on its tab control stays where it is. It is a quick toggle
tied to the tabs' counts, not a question about the show, and folding it in would hide it behind the
sheet.

## Showing that it is on

There is not room for a row of active-filter chips under the header, so:

- **A filter button in the page header**, tinted or marked with a dot while any group is set. Tapping
  it opens the filter sheet, which has Clear.
- **The empty state changes wording** while a filter is on: "Nothing matches your filter" with a Clear
  button, in place of the normal empty copy. This costs no space because the empty state already fills
  it, and it is the case that matters most: an empty page explained only by a small dot reads as lost
  data.
- **Library tab counts count only what the filter shows**, so the numbers match the list.

## Storage

The setting is per profile, on each device, remembered across launches, and not synced. It is a view
preference, not data about a show, and another device or household member has no use for it. The
header indicator is what makes remembering it safe.

## Implementation notes

- Both clients decide matches through a shared-rule helper held to cases in the shared fixture, as
  Watch Now sections and Library groups already are, so the two clients cannot drift on what "Liked"
  or "Recommended by Sid" means.
- A recommender matches by friend (contact) id when the row has one, else by its text name, so a name
  never added as a friend can still be picked.
- The sheet lists only people who appear as a recommender on something in the profile, so it never
  offers a choice that matches nothing.
