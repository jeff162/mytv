// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:material_ui/material_ui.dart';

import '../local/local_models.dart';
import '../shows/held_layout.dart';

typedef HeldSection = ({String key, List<LocalShow> shows});

/// Holds a list's layout for the visit (see [holdLayout]) and builds with the
/// titles it holds, as the web `useHeldLayout` does. A visit starts when this
/// is first built (the home screen replaces the page on a tab switch) and
/// when [viewKey] changes: another profile, filter or tab within the page.
/// A key value rather than a widget key, so a change keeps the scroll view.
class HeldLayoutBuilder extends StatefulWidget {
  const HeldLayoutBuilder({
    super.key,
    required this.viewKey,
    required this.live,
    required this.libraryShows,
    required this.builder,
  });

  final String viewKey;

  /// The layout the rules give now.
  final List<LayoutSection> live;

  /// Every title in the profile, so one an edit takes out of the page filter
  /// or the rules' lists is still found.
  final List<LocalShow> libraryShows;
  final Widget Function(BuildContext context, List<HeldSection> sections)
  builder;

  @override
  State<HeldLayoutBuilder> createState() => _HeldLayoutBuilderState();
}

class _HeldLayoutBuilderState extends State<HeldLayoutBuilder> {
  List<LayoutSection>? _held;

  @override
  void didUpdateWidget(HeldLayoutBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewKey != widget.viewKey) _held = null;
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final show in widget.libraryShows) show.id: show};
    // Holding the same layout again changes nothing, so an extra build is
    // harmless.
    final held = holdLayout(_held, widget.live, byId.keys.toSet());
    _held = held;
    return widget.builder(context, [
      for (final section in held)
        (key: section.key, shows: [for (final id in section.ids) ?byId[id]]),
    ]);
  }
}

List<LocalShow> heldSectionShows(List<HeldSection> sections, String key) =>
    sections.where((section) => section.key == key).firstOrNull?.shows ??
    const [];
