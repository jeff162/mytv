import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/sources/source_edit_sheet.dart';
import 'package:mytv_flutter/src/sources/sources_page.dart';

LocalSource _source(
  String id,
  String name, {
  bool isActive = true,
  String type = 'streaming',
  String? aliasFor,
  String? providedBy,
}) {
  return LocalSource(
    id: id,
    profileId: 'profile-1',
    name: name,
    type: type,
    isActive: isActive,
    updatedAt: 1782864000000,
    aliasForSourceId: aliasFor,
    providedBySourceId: providedBy,
  );
}

class _Calls {
  final added = <String>[];
  final activated = <String>[];
  final suspended = <String>[];
  final deleted = <String>[];
  final edits = <(String, SourceEdit)>[];
  final customs = <String>[];
  final notices = <String>[];

  /// What [SourcesPage.onSaveEdit] resolves to.
  bool saveSucceeds = true;
}

Widget _page(List<LocalSource> sources, _Calls calls) {
  return MaterialApp(
    home: SourcesPage(
      sources: sources,
      onAddService: (name, type) => calls.added.add('$name/$type'),
      onActivate: (source) => calls.activated.add(source.id),
      onSuspend: (source) => calls.suspended.add(source.id),
      onDelete: (source) => calls.deleted.add(source.id),
      onSaveEdit: (source, edit) async {
        calls.edits.add((source.id, edit));
        return calls.saveSucceeds;
      },
      onAddCustom: (name, type, networkName) =>
          calls.customs.add('$name/$type/$networkName'),
      onNotice: calls.notices.add,
    ),
  );
}

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

/// The pencil on the tile named [name].
Finder _editButtonFor(String name) {
  return find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(Stack)).first,
    matching: find.byTooltip('Edit source'),
  );
}

/// The group heading a tile sits under: the nearest heading above it.
String _groupOf(WidgetTester tester, String tileName) {
  const headings = ['ACTIVE', 'MAPPED', 'SUSPENDED', 'AVAILABLE'];
  final tileY = tester.getTopLeft(find.text(tileName)).dy;
  String? group;
  var groupY = double.negativeInfinity;
  for (final heading in headings) {
    final finder = find.textContaining(heading);
    if (finder.evaluate().isEmpty) continue;
    final y = tester.getTopLeft(finder.first).dy;
    if (y < tileY && y > groupY) {
      group = heading;
      groupY = y;
    }
  }
  return group ?? 'none';
}

void main() {
  testWidgets('tiles are grouped by whether they can be watched now', (
    tester,
  ) async {
    _useTallView(tester);
    final sources = [
      _source('netflix', 'netflix'),
      _source('hulu', 'Hulu', isActive: false),
      _source('directv', 'DirecTV', isActive: false),
      _source('bravo', 'Bravo', providedBy: 'directv'),
      _source('hbo', 'HBO Max', aliasFor: 'netflix'),
    ];
    await tester.pumpWidget(_page(sources, _Calls()));

    expect(_groupOf(tester, 'netflix'), 'ACTIVE');
    expect(_groupOf(tester, 'Hulu'), 'SUSPENDED');
    expect(_groupOf(tester, 'DirecTV'), 'SUSPENDED');
    // Linked sources go under Mapped whatever their state.
    expect(_groupOf(tester, 'Bravo'), 'MAPPED');
    expect(_groupOf(tester, 'HBO Max'), 'MAPPED');
    expect(_groupOf(tester, 'Peacock'), 'AVAILABLE');
    // A major service already added (in any case) is not offered again.
    expect(find.text('Netflix'), findsNothing);
    expect(find.text('Via DirecTV'), findsOneWidget);
    expect(find.text('Same as netflix'), findsOneWidget);
  });

  testWidgets('A-Z lists every tile without groups', (tester) async {
    _useTallView(tester);
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], _Calls()));

    await tester.tap(find.byTooltip('Toggle sort order'));
    await tester.pump();

    expect(find.textContaining('ACTIVE'), findsNothing);
    expect(find.textContaining('AVAILABLE'), findsNothing);
    expect(find.text('Hulu'), findsOneWidget);
    expect(find.text('Peacock'), findsOneWidget);
  });

  testWidgets('tapping an available service adds it', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page(const [], calls));

    await tester.tap(find.text('Over the Air'));
    await tester.pump();

    expect(calls.added, ['Over the Air/ota']);
  });

  testWidgets('an active source suspends on the second tap only', (
    tester,
  ) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.text('Hulu'));
    await tester.pump();
    expect(calls.suspended, isEmpty);
    expect(find.text('TAP AGAIN'), findsOneWidget);

    await tester.tap(find.text('Hulu'));
    await tester.pump();
    expect(calls.suspended, ['hulu']);
  });

  testWidgets('the suspend confirmation expires', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.text('Hulu'));
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('TAP AGAIN'), findsNothing);

    await tester.tap(find.text('Hulu'));
    await tester.pump();
    expect(calls.suspended, isEmpty);
  });

  testWidgets('an alias suspends the source it names', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _page([
        _source('max', 'Max'),
        _source('hbo', 'HBO Max', aliasFor: 'max'),
      ], calls),
    );

    await tester.tap(find.text('HBO Max'));
    await tester.tap(find.text('HBO Max'));
    await tester.pump();

    expect(calls.suspended, ['max']);
  });

  testWidgets('a suspended source turns on with one tap', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _page([_source('hulu', 'Hulu', isActive: false)], calls),
    );

    await tester.tap(find.text('Hulu'));
    await tester.pump();

    expect(calls.activated, ['hulu']);
  });

  testWidgets('a channel off only because its provider is turns the '
      'provider on', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _page([
        _source('directv', 'DirecTV', isActive: false),
        _source('bravo', 'Bravo', providedBy: 'directv'),
      ], calls),
    );

    await tester.tap(find.text('Bravo'));
    await tester.pump();

    expect(calls.activated, ['directv']);
  });

  testWidgets('the trash deletes on the second tap', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.byTooltip('Remove source'));
    await tester.pump();
    expect(calls.deleted, isEmpty);

    await tester.tap(find.byTooltip('Tap again to delete'));
    await tester.pump();
    expect(calls.deleted, ['hulu']);
    expect(calls.suspended, isEmpty);
  });

  testWidgets('the trash only cancels a waiting suspend', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.text('Hulu'));
    await tester.pump();
    expect(find.text('TAP AGAIN'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove source'));
    await tester.pump();
    expect(find.text('TAP AGAIN'), findsNothing);
    expect(find.byTooltip('Tap again to delete'), findsNothing);
    expect(calls.deleted, isEmpty);
    expect(calls.suspended, isEmpty);
  });

  testWidgets('the tile only cancels a waiting delete', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.byTooltip('Remove source'));
    await tester.pump();
    expect(find.byTooltip('Tap again to delete'), findsOneWidget);

    await tester.tap(find.text('Hulu'));
    await tester.pump();
    expect(find.byTooltip('Tap again to delete'), findsNothing);
    expect(find.text('TAP AGAIN'), findsNothing);
    expect(calls.deleted, isEmpty);
    expect(calls.suspended, isEmpty);
  });

  testWidgets('Add Custom Source adds from a form in the page', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page(const [], calls));

    await tester.tap(find.text('Add Custom Source'));
    await tester.pumpAndSettle();

    // Add does nothing until there is a name.
    await tester.tap(find.text('Add'));
    await tester.pump();
    expect(calls.customs, isEmpty);

    await tester.enterText(find.byType(TextField), '  Plex ');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(calls.customs, ['Plex/streaming/null']);
    expect(find.text('Add Custom Source'), findsOneWidget);
  });

  testWidgets('an OTA source keeps its network; streaming drops it', (
    tester,
  ) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page(const [], calls));

    await tester.tap(find.text('Add Custom Source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OTA / Local'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(0), 'Antenna');
    await tester.enterText(find.byType(TextField).at(1), 'CBS');
    // Back to streaming: the network field goes and is not saved.
    await tester.tap(find.text('Streaming'));
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Custom Source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OTA / Local'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(0), 'Antenna 2');
    await tester.enterText(find.byType(TextField).at(1), ' CBS ');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(calls.customs, ['Antenna/streaming/null', 'Antenna 2/ota/CBS']);
  });

  testWidgets('a name already listed is refused and the form stays open', (
    tester,
  ) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.text('Add Custom Source'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'hulu');
    await tester.pump();
    await tester.tap(find.text('Add'));
    await tester.pump();

    expect(calls.customs, isEmpty);
    expect(calls.notices, hasLength(1));
    expect(find.text('Add Custom Source'), findsNothing);
  });

  testWidgets('Edit links a source to another one', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _page([_source('max', 'Max'), _source('hbo', 'HBO Max')], calls),
    );

    await tester.tap(_editButtonFor('HBO Max'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Source'), findsOneWidget);

    await tester.tap(find.text('Same as'));
    await tester.pump();
    // Save waits for a source to be picked.
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();
    expect(calls.edits, isEmpty);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Max').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    expect(calls.edits, hasLength(1));
    final (id, edit) = calls.edits.single;
    expect(id, 'hbo');
    expect(edit.name, 'HBO Max');
    expect(edit.aliasForSourceId, 'max');
    expect(edit.providedBySourceId, isNull);
    expect(find.text('Edit Source'), findsNothing);
  });

  testWidgets('Edit opens with the current link chosen', (tester) async {
    _useTallView(tester);
    final calls = _Calls();
    await tester.pumpWidget(
      _page([
        _source('directv', 'DirecTV'),
        _source('bravo', 'Bravo', providedBy: 'directv'),
      ], calls),
    );

    await tester.tap(_editButtonFor('Bravo'));
    await tester.pumpAndSettle();
    expect(find.text('UNDERLYING PROVIDER'), findsOneWidget);

    // Standalone clears the link.
    await tester.tap(find.text('Standalone'));
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    final (id, edit) = calls.edits.single;
    expect(id, 'bravo');
    expect(edit.providedBySourceId, isNull);
    expect(edit.aliasForSourceId, isNull);
  });

  testWidgets('Edit refuses an empty name and stays open when saving fails', (
    tester,
  ) async {
    _useTallView(tester);
    final calls = _Calls()..saveSucceeds = false;
    await tester.pumpWidget(_page([_source('hulu', 'Hulu')], calls));

    await tester.tap(find.byTooltip('Edit source'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();
    expect(calls.edits, isEmpty);
    expect(calls.notices, hasLength(1));

    await tester.enterText(find.byType(TextField), 'Hulu Live');
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
    expect(calls.edits.single.$2.name, 'Hulu Live');
    expect(find.text('Edit Source'), findsOneWidget);
  });
}
