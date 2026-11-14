import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/service_picker.dart';
import 'package:mytv_flutter/src/sources/source_helper.dart';

LocalSource _source(
  String name, {
  String type = 'streaming',
  String? aliasFor,
}) => LocalSource(
  id: name.toLowerCase(),
  aliasForSourceId: aliasFor,
  profileId: 'profile-1',
  name: name,
  type: type,
  isActive: true,
  updatedAt: 1782864000000,
);

/// Hosts the picker the way the show dialogs do: the dialog owns the value.
Future<List<String>> _pumpPicker(
  WidgetTester tester, {
  String value = '',
  ServiceSuggestions suggestions = ServiceSuggestions.none,
  List<LocalSource> sources = const [],
}) async {
  final picked = <String>[];
  var current = value;
  await tester.pumpWidget(
    // A fresh key so a second pump in one test starts with the list closed.
    MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => ServicePicker(
              value: current,
              sources: sources,
              suggestions: suggestions,
              onChanged: (name) {
                picked.add(name);
                setState(() => current = name);
              },
            ),
          ),
        ),
      ),
    ),
  );
  return picked;
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('with no matching source, offers TMDB\'s pick as a hint', (
    tester,
  ) async {
    final picked = await _pumpPicker(
      tester,
      suggestions: const ServiceSuggestions(matches: [], hint: 'Netflix'),
      sources: [_source('Hulu')],
    );
    expect(find.text('Suggested: Netflix'), findsOneWidget);
    expect(picked, isEmpty);
    await _open(tester);
    expect(find.text('AI SUGGESTION'), findsOneWidget);
    expect(find.text('AVAILABLE ON'), findsNothing);
    expect(find.text('Hulu'), findsOneWidget);
  });

  testWidgets('lists matching sources first, and suggests only a single one', (
    tester,
  ) async {
    await _pumpPicker(
      tester,
      suggestions: const ServiceSuggestions(
        matches: ['Hulu', 'Disney+'],
        hint: null,
      ),
      sources: [_source('Disney+'), _source('Hulu'), _source('Netflix')],
    );
    expect(find.text('Select a service...'), findsOneWidget);
    await _open(tester);
    expect(find.text('AI SUGGESTION'), findsNothing);
    final order = [
      'AVAILABLE ON',
      'Hulu',
      'Disney+',
      'MY SOURCES',
      'Netflix',
    ].map((text) => tester.getTopLeft(find.text(text)).dy).toList();
    expect(order, [...order]..sort());

    await _pumpPicker(
      tester,
      suggestions: const ServiceSuggestions(matches: ['Hulu'], hint: null),
      sources: [_source('Hulu')],
    );
    expect(find.text('Suggested: Hulu'), findsOneWidget);
  });

  testWidgets('picking a source chooses it and closes the list', (
    tester,
  ) async {
    final picked = await _pumpPicker(
      tester,
      sources: [
        _source('Hulu'),
        _source('Antenna', type: 'ota'),
      ],
    );
    await _open(tester);
    await tester.tap(find.text('Antenna'));
    await tester.pumpAndSettle();

    expect(picked, ['Antenna']);
    expect(find.text('MY SOURCES'), findsNothing);
    expect(find.text('Antenna'), findsOneWidget);
  });

  testWidgets('popular services leave out sources, and a custom name is '
      'trimmed', (tester) async {
    final picked = await _pumpPicker(tester, sources: [_source('Netflix')]);
    await _open(tester);
    await tester.tap(find.text('ADD OR SEARCH MORE'));
    await tester.pumpAndSettle();

    expect(find.text('Hulu'), findsOneWidget);
    expect(find.text('Netflix'), findsNothing);

    // Add does nothing until a name is typed.
    await tester.tap(find.text('ADD'));
    await tester.pump();
    expect(picked, isEmpty);

    await tester.enterText(find.byType(TextField), '  Criterion  ');
    await tester.pump();
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(picked, ['Criterion']);
  });

  testWidgets('Override switches to the suggestion, and treats aliases as '
      'one service', (tester) async {
    final sources = [
      _source('Disney+'),
      _source('Disney Plus', aliasFor: 'disney+'),
      _source('Hulu'),
    ];
    const suggestions = ServiceSuggestions(matches: ['Disney+'], hint: null);

    await _pumpPicker(
      tester,
      value: 'Disney Plus',
      suggestions: suggestions,
      sources: sources,
    );
    expect(find.text('Override'), findsNothing);

    final picked = await _pumpPicker(
      tester,
      value: 'Hulu',
      suggestions: suggestions,
      sources: sources,
    );
    await tester.tap(find.text('Override'));
    await tester.pumpAndSettle();

    expect(picked, ['Disney+']);
    expect(find.text('Override'), findsNothing);
  });
}
