// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// One section of a list: its key and the ids of the titles in it, in order.
typedef LayoutSection = ({String key, List<String> ids});

/// Keeps a list's layout through a visit, mirroring the web `holdLayout`
/// (`heldLayout.ts`, which has the rules and why). The shared fixture
/// `test/fixtures/held-layout.json` holds both clients to the same result, so
/// change them together.
///
/// [held] is null when a visit starts, which takes the rules' layout ([live])
/// as it is. [present] is every title id in the profile, filtered out or not.
List<LayoutSection> holdLayout(
  List<LayoutSection>? held,
  List<LayoutSection> live,
  Set<String> present,
) {
  if (held == null) {
    return [
      for (final section in live)
        if (section.ids.isNotEmpty) section,
    ];
  }
  final heldIds = {for (final section in held) ...section.ids};
  final heldKeys = {for (final section in held) section.key};
  final keys = _placeNew(
    [for (final section in held) section.key],
    [for (final section in live) section.key],
    (key) => !heldKeys.contains(key),
  );
  final sections = <LayoutSection>[
    for (final key in keys)
      (
        key: key,
        ids: _placeNew(
          sectionIds(held, key).where(present.contains).toList(),
          sectionIds(live, key),
          (id) => !heldIds.contains(id),
        ),
      ),
  ];
  return sections.where((section) => section.ids.isNotEmpty).toList();
}

List<String> sectionIds(List<LayoutSection> layout, String key) =>
    layout.where((section) => section.key == key).firstOrNull?.ids ?? const [];

/// [held] in its own order, with each item of [live] that [isNew] accepts
/// placed just after the last held item before it in [live], or first.
List<String> _placeNew(
  List<String> held,
  List<String> live,
  bool Function(String item) isNew,
) {
  final heldSet = held.toSet();
  final first = <String>[];
  final after = <String, List<String>>{};
  String? anchor;
  for (final item in live) {
    if (isNew(item)) {
      (anchor == null ? first : after.putIfAbsent(anchor, () => [])).add(item);
    } else if (heldSet.contains(item)) {
      anchor = item;
    }
  }
  return [
    ...first,
    for (final item in held) ...[item, ...?after[item]],
  ];
}
