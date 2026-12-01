import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/home/library_tab_content.dart';
import 'package:mytv_flutter/src/home/page_filter_sheet.dart';
import 'package:mytv_flutter/src/home/page_filter_store.dart';
import 'package:mytv_flutter/src/home/list_controls_bar.dart';
import 'package:mytv_flutter/src/shows/list_controls.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/page_filter.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

LocalRecommender _row(String parentId, String name, {String? contactId}) =>
    LocalRecommender(
      id: '$parentId:$name',
      profileId: 'profile-1',
      parentKind: 'show',
      parentId: parentId,
      contactId: contactId,
      name: name,
      createdAt: 1,
    );

void main() {
  final rows = [_row('s1', 'Sid', contactId: 'c-sid'), _row('s2', 'Alex')];

  Future<List<PageFilter>> openSheet(
    WidgetTester tester, {
    FilterPage page = FilterPage.library,
    PageFilter filter = PageFilter.empty,
  }) async {
    final changes = <PageFilter>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPageFilterSheet(
              context: context,
              page: page,
              filter: filter,
              recommenders: rows,
              onChanged: changes.add,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return changes;
  }

  testWidgets('choices apply as they are tapped, each group on its own', (
    tester,
  ) async {
    final changes = await openSheet(tester);

    await tester.tap(find.text('Sid'));
    await tester.pump();
    await tester.tap(find.text('Liked it'));
    await tester.pump();
    await tester.tap(find.text('Suggest to others'));
    await tester.pump();

    expect(changes.last.recommendedBy, {'contact:c-sid'});
    expect(changes.last.ratings, {RatingChoice.liked});
    expect(changes.last.suggestToOthers, isTrue);

    // Tapping a picked person again drops them and keeps the rest.
    await tester.tap(find.text('Sid'));
    await tester.pump();
    expect(changes.last.recommendedBy, isEmpty);
    expect(changes.last.ratings, {RatingChoice.liked});
  });

  testWidgets('Recs offers only Recommended by and Type, and Clear keeps the '
      'rest', (tester) async {
    final changes = await openSheet(
      tester,
      page: FilterPage.recs,
      filter: const PageFilter(
        recommendedBy: {'name:alex'},
        ratings: {RatingChoice.ok},
      ),
    );

    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('TYPE'), findsOneWidget);
    expect(find.text('OK'), findsNothing);
    expect(find.text('Suggest to others'), findsNothing);

    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(changes.single.recommendedBy, isEmpty);
    expect(changes.single.ratings, {RatingChoice.ok});

    // Nothing Recs reads is set now, so Clear does nothing.
    await tester.tap(find.text('Clear'));
    await tester.pump();
    expect(changes, hasLength(1));
  });

  testWidgets('Type is one choice on the Archive, and left off Active and '
      'Suspended', (tester) async {
    final changes = await openSheet(tester, page: FilterPage.archive);
    await tester.tap(find.text('Movies'));
    await tester.pump();
    expect(changes.last.mediaType, MediaType.movie);
    await tester.tap(find.text('TV'));
    await tester.pump();
    expect(changes.last.mediaType, MediaType.tv);
    await tester.tap(find.text('Both'));
    await tester.pump();
    expect(changes.last.mediaType, isNull);
    expect(changes.last.isOn, isFalse);

    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await openSheet(tester, page: FilterPage.library);
    expect(find.text('TYPE'), findsNothing);
  });

  testWidgets('the header button shows a dot only while the filter is on', (
    tester,
  ) async {
    Future<void> pump(bool isOn) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageFilterButton(isOn: isOn, onPressed: () {}),
        ),
      ),
    );
    await pump(false);
    expect(find.byKey(const ValueKey('page-filter-dot')), findsNothing);
    await pump(true);
    expect(find.byKey(const ValueKey('page-filter-dot')), findsOneWidget);
  });

  testWidgets('an empty Library tab says the filter hides it, with Clear', (
    tester,
  ) async {
    var cleared = false;
    Future<void> pump({VoidCallback? onClearFilter}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryTabContent(
            hasSuspendedShows: false,
            newCounts: const [0, 0, 0],
            selectedBucketIndex: 0,
            filterNewOnly: false,
            onBucketSelected: (_) {},
            onToggleNewFilter: () {},
            visibleShows: const [],
            libraryShows: const [],
            viewKey: '',
            listKey: '',
            onRefresh: () async {},
            controls: ListControls(
              search: '',
              onSearch: (_) {},
              sort: ListSort.title,
              onSort: (_) {},
            ),
            searchable: const [],
            showsEmptyMessage: 'Watchlist is empty.',
            sources: const [],
            posterUrlForPath: (_) => null,
            onAddShow: () {},
            onUpdateProgress: (_) {},
            onArchiveShow: (_) {},
            onEditNotes: (_) {},
            onRestoreShow: (_) {},
            onStartWatching: (_) {},
            onWatchLater: (_) {},
            onShareShow: (_) {},
            onDeleteShow: (_) {},
            onManageSources: () {},
            shareSelection: null,
            onCancelShare: () {},
            onShareSelected: () {},
            onClearFilter: onClearFilter,
          ),
        ),
      ),
    );

    await pump();
    expect(find.text('Watchlist is empty.'), findsOneWidget);
    expect(find.text('Clear Filter'), findsNothing);

    await pump(onClearFilter: () => cleared = true);
    expect(find.text('Watchlist is empty.'), findsNothing);
    await tester.tap(find.text('Clear Filter'));
    expect(cleared, isTrue);
  });

  group('PageFilterStore', () {
    test('keeps each profile apart and remembers what is set', () async {
      final settings = <String, String>{};
      PageFilterStore store() => PageFilterStore(
        readSetting: (key) async => settings[key],
        writeSetting: (key, value) async => settings[key] = value,
      );

      final first = store();
      expect(first.filterFor('p1').isOn, isFalse);
      await pumpEventQueue();
      first.set('p1', const PageFilter(suggestToOthers: true));
      await pumpEventQueue();

      final relaunched = store();
      relaunched.filterFor('p1');
      relaunched.filterFor('p2');
      await pumpEventQueue();
      expect(relaunched.filterFor('p1').suggestToOthers, isTrue);
      expect(relaunched.filterFor('p2').isOn, isFalse);
    });

    test('a change made while the stored filter loads wins', () async {
      final read = Completer<String?>();
      final store = PageFilterStore(
        readSetting: (_) => read.future,
        writeSetting: (_, _) async {},
      );

      store.filterFor('p1');
      store.set('p1', const PageFilter(ratings: {RatingChoice.ok}));
      read.complete(const PageFilter(suggestToOthers: true).encode());
      await pumpEventQueue();

      expect(store.filterFor('p1').ratings, {RatingChoice.ok});
      expect(store.filterFor('p1').suggestToOthers, isFalse);
    });
  });
}
