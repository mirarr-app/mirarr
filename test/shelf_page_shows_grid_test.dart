@TestOn('vm')
library;

import 'dart:io';

import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/functions/navigation_provider.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/functions/themeprovider_class.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:Mirarr/widgets/shelf_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryWatchHistoryDatabase implements WatchHistoryDatabase {
  _InMemoryWatchHistoryDatabase(this._items);

  final List<WatchHistoryItem> _items;

  @override
  Future<List<WatchHistoryItem>> getAllWatchHistory() async =>
      List<WatchHistoryItem>.from(_items);

  @override
  Future<void> deleteWatchHistoryItem(int id, {bool trackSync = true}) async {
    _items.removeWhere((item) => item.id == id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('mirarr_shelf_grid_test');
    Hive.init(tempDir.path);
    await Hive.openBox('tmdbRuntimes');
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'Shows grid and compact cards render episode count pills with contrasting ColorScheme colors',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 7, 27);
    final db = _InMemoryWatchHistoryDatabase([
      WatchHistoryItem(
        id: 1,
        tmdbId: 95396,
        title: 'Severance',
        type: 'tv',
        watchedAt: now,
        seasonNumber: 1,
        episodeNumber: 1,
        episodeTitle: 'Good News About Hell',
      ),
      WatchHistoryItem(
        id: 2,
        tmdbId: 95396,
        title: 'Severance',
        type: 'tv',
        watchedAt: now.add(const Duration(minutes: 50)),
        seasonNumber: 1,
        episodeNumber: 2,
        episodeTitle: 'Half Loop',
      ),
    ]);

    final theme = AppThemes.orangeTheme;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => NavigationProvider()),
          ChangeNotifierProvider(create: (_) => RegionProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider(theme)),
        ],
        child: MaterialApp(
          theme: theme,
          home: ShelfPage(database: db),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Shows'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.grid_view));
    await tester.pumpAndSettle();

    final detailedPillTextFinder = find.text('2 Eps');
    expect(detailedPillTextFinder, findsOneWidget);

    final detailedText = tester.widget<Text>(detailedPillTextFinder);
    expect(detailedText.style?.color, equals(theme.colorScheme.onPrimary));
    expect(detailedText.style?.color, isNot(equals(Colors.black)));

    final detailedPillContainer = tester.widget<Container>(
      find
          .ancestor(
            of: detailedPillTextFinder,
            matching: find.byType(Container),
          )
          .first,
    );
    final detailedDecoration =
        detailedPillContainer.decoration! as BoxDecoration;
    expect(detailedDecoration.color, equals(theme.colorScheme.primary));
    expect(detailedDecoration.color, isNot(equals(theme.primaryColor)));

    await tester.tap(find.byIcon(Icons.grid_on_outlined));
    await tester.pumpAndSettle();

    final compactPillTextFinder = find.descendant(
      of: find.byType(GridView),
      matching: find.text('2'),
    );
    expect(compactPillTextFinder, findsOneWidget);

    final compactText = tester.widget<Text>(compactPillTextFinder);
    expect(compactText.style?.color, equals(theme.colorScheme.onPrimary));

    final compactPillContainer = tester.widget<Container>(
      find
          .ancestor(
            of: compactPillTextFinder,
            matching: find.byType(Container),
          )
          .first,
    );
    final compactDecoration = compactPillContainer.decoration! as BoxDecoration;
    expect(compactDecoration.color, equals(theme.colorScheme.primary));
    expect(compactDecoration.color, isNot(equals(theme.primaryColor)));
  });
}
