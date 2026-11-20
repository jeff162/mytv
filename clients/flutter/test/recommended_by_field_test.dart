import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommended_by_field.dart';
import 'package:mytv_flutter/src/recommendations/recommender_rows.dart';

void main() {
  const dave = LocalContact(
    id: 'c-dave',
    profileId: 'me',
    name: 'Dave R',
    updatedAt: 1,
  );
  const otherDave = LocalContact(
    id: 'c-dave-k',
    profileId: 'me',
    name: 'Dave K',
    updatedAt: 1,
  );

  late List<RecommenderEntry> entries;
  late List<(List<String>, String)> linked;
  late List<String> addedFriends;

  Future<void> pump(
    WidgetTester tester, {
    List<RecommenderEntry> initial = const [],
    List<LocalRecommender> recommenders = const [],
  }) async {
    entries = initial;
    linked = [];
    addedFriends = [];
    final data = RecommendedByContext(
      contacts: const [dave, otherDave],
      recommenders: recommenders,
      titleOf: (row) => 'Title of ${row.parentId}',
      addFriend: (name) async {
        addedFriends.add(name);
        return LocalContact(
          id: 'c-new',
          profileId: 'me',
          name: name,
          updatedAt: 2,
        );
      },
      linkRows: (rows, contactId) async =>
          linked.add(([for (final row in rows) row.parentId], contactId)),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => RecommendedByField(
              entries: entries,
              onChanged: (next) => setState(() => entries = next),
              data: data,
              excludeKind: 'show',
              excludeId: 'this-show',
            ),
          ),
        ),
      ),
    );
  }

  Finder input() => find.byType(TextField);

  // Friends can share a name, so typing never links on its own: every
  // matching friend is listed, and the name can be kept as text.
  testWidgets('typing lists every matching friend and the name as text', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(input());
    await tester.enterText(input(), 'dave');
    await tester.pump();
    expect(find.widgetWithText(ListTile, 'Dave K'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Dave R'), findsOneWidget);
    expect(find.text('Use “dave” as text'), findsOneWidget);

    await tester.tap(find.widgetWithText(ListTile, 'Dave R'));
    await tester.pump();
    expect(entries, [(contactId: 'c-dave', name: 'Dave R')]);
  });

  testWidgets('a linked entry can be kept as text, and any entry removed', (
    tester,
  ) async {
    await pump(
      tester,
      initial: [
        (contactId: 'c-dave', name: 'Dave R'),
        (contactId: null, name: 'Uncle Bob'),
      ],
    );
    await tester.tap(find.text('Dave R'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unlink from friend'));
    await tester.pumpAndSettle();
    expect(entries.first, (contactId: null, name: 'Dave R'));

    await tester.tap(find.text('Uncle Bob'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(entries, [(contactId: null, name: 'Dave R')]);
  });

  testWidgets('a text entry can be linked to the friend it means', (
    tester,
  ) async {
    await pump(tester, initial: [(contactId: null, name: 'Dave')]);
    await tester.tap(find.text('Dave'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link to a friend…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dave K'));
    await tester.pumpAndSettle();
    expect(entries, [(contactId: 'c-dave-k', name: 'Dave K')]);
  });

  testWidgets('Add as friend links the entry and offers the other shows', (
    tester,
  ) async {
    LocalRecommender text(String parentId, String parentKind) =>
        LocalRecommender(
          id: '$parentKind:$parentId:name:uncle bob',
          profileId: 'me',
          parentKind: parentKind,
          parentId: parentId,
          name: 'Uncle Bob',
          createdAt: 1,
        );
    await pump(
      tester,
      initial: [(contactId: null, name: 'Uncle Bob')],
      recommenders: [
        text('this-show', 'show'),
        text('other-show', 'show'),
        text('a-rec', 'recommendation'),
      ],
    );
    await tester.tap(find.text('Uncle Bob'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add as friend'));
    await tester.pumpAndSettle();

    expect(addedFriends, ['Uncle Bob']);
    expect(entries, [(contactId: 'c-new', name: 'Uncle Bob')]);
    // The show being edited is not offered again; the rest start ticked.
    expect(find.text('Is this Uncle Bob?'), findsOneWidget);
    expect(find.text('Title of this-show'), findsNothing);
    await tester.tap(find.text('Link'));
    await tester.pumpAndSettle();
    expect(linked.single.$1.toSet(), {'other-show', 'a-rec'});
    expect(linked.single.$2, 'c-new');
  });
}
