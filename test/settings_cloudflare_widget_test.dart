@TestOn('vm')
library;

import 'dart:convert';

import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/database/watch_history_sync_hooks.dart';
import 'package:Mirarr/functions/cloudflare_provider.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/functions/themeprovider_class.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/sync_state_store.dart';
import 'package:Mirarr/widgets/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryWatchHistoryDatabase implements WatchHistoryDatabase {
  final Map<String, WatchHistoryItem> _items = {};
  int _nextId = 1;

  @override
  Future<int> getWatchHistoryCount() async => _items.length;

  @override
  Future<List<WatchHistoryItem>> getAllWatchHistory() async =>
      _items.values.toList();

  @override
  Future<void> importWatchHistory(List<WatchHistoryItem> items,
      {bool trackSync = true}) async {
    for (final item in items) {
      final key = WatchHistorySyncHooks.itemKey(item);
      final existing = _items[key];
      final id = existing?.id ?? item.id ?? _nextId++;
      _items[key] = item.copyWith(id: id);
    }
    if (trackSync && items.isNotEmpty) {
      WatchHistorySyncHooks.notifyUpserted(items);
    }
  }

  @override
  Future<void> deleteWatchHistoryItemsBatch(List<int> ids,
      {bool trackSync = true}) async {
    final removed = <WatchHistoryItem>[];
    _items.removeWhere((_, item) {
      if (item.id != null && ids.contains(item.id)) {
        removed.add(item);
        return true;
      }
      return false;
    });
    if (trackSync && removed.isNotEmpty) {
      WatchHistorySyncHooks.notifyDeleted(removed);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildApp(CloudflareProvider cloudflareProvider) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
            create: (_) => ThemeProvider(AppThemes.orangeTheme)),
        ChangeNotifierProvider(create: (_) => RegionProvider()),
        ChangeNotifierProvider.value(value: cloudflareProvider),
      ],
      child: MaterialApp(
        theme: AppThemes.orangeTheme,
        home: const SettingsPage(),
      ),
    );
  }

  testWidgets('Cloudflare Sync UI validates password, connects, syncs, and clears',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final mockHttp = MockClient((request) async {
      if (request.headers['Authorization'] != 'Bearer my-secret-pw') {
        return http.Response(
          json.encode({'ok': false, 'error': 'Unauthorized'}),
          401,
        );
      }
      if (request.url.path.endsWith('/status')) {
        return http.Response(
          json.encode({
            'ok': true,
            'active_count': 1,
            'tombstone_count': 0,
            'server_time': 123456,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/sync')) {
        return http.Response(
          json.encode({'ok': true, 'server_time': 123457, 'applied_count': 0}),
          200,
        );
      }
      if (request.url.path.endsWith('/items')) {
        return http.Response(
          json.encode({
            'ok': true,
            'server_time': 123458,
            'has_more': false,
            'items': [
              {
                'item_key': '603_movie_null_null',
                'tmdb_id': 603,
                'title': 'The Matrix',
                'type': 'movie',
                'poster_path': null,
                'watched_at': 1000,
                'season_number': null,
                'episode_number': null,
                'episode_title': null,
                'user_rating': null,
                'notes': null,
                'updated_at': 1000,
                'deleted': false,
              }
            ],
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    final cloudflareProvider = CloudflareProvider(
      stateStore: SyncStateStore(InMemorySyncStorage()),
      localDb: _InMemoryWatchHistoryDatabase(),
      client: ApiClient.custom(mockHttp),
    );
    await cloudflareProvider.loadConfig();

    await tester.pumpWidget(buildApp(cloudflareProvider));
    await tester.pumpAndSettle();

    expect(find.text('Cloudflare Sync'), findsOneWidget);
    expect(find.text('Cloudflare Setup Guide'), findsOneWidget);
    expect(find.textContaining('Supabase'), findsNothing);

    // Tapping Save Configuration with empty fields when unconfigured validates URL
    await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your Cloudflare Worker URL'), findsOneWidget);

    // Enter URL without password -> validation error
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Cloudflare Worker URL'),
      'https://mirarr-sync.example.workers.dev',
    );
    await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter the Worker password'), findsOneWidget);
    expect(cloudflareProvider.isConfigured, isFalse);

    // Enter wrong password -> 401 feedback
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Worker Password'),
      'wrong-pw',
    );
    await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.pumpAndSettle();
    expect(cloudflareProvider.isConfigured, isTrue);
    expect(cloudflareProvider.lastAuthFailed, isTrue);
    expect(
      find.text('Worker password was rejected (401 Unauthorized)'),
      findsOneWidget,
    );

    // Enter valid password -> connects and shows sync controls
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Worker Password'),
      'my-secret-pw',
    );
    await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save Configuration'));
    await tester.pumpAndSettle();

    expect(cloudflareProvider.lastAuthFailed, isFalse);
    expect(find.text('Cloudflare Worker configured'), findsOneWidget);
    expect(find.text('Remote items: 1'), findsOneWidget);
    expect(find.text('Sync Now'), findsOneWidget);
    expect(find.text('Force Upload'), findsOneWidget);
    expect(find.text('Force Download'), findsOneWidget);

    // Tap Sync Now -> pulls The Matrix into local DB
    await tester.ensureVisible(find.text('Sync Now'));
    await tester.tap(find.text('Sync Now'));
    await tester.pumpAndSettle();

    expect(find.text('Local items: 1'), findsOneWidget);

    // Clear configuration
    await tester.ensureVisible(find.text('Clear'));
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(cloudflareProvider.isConfigured, isFalse);
    expect(find.text('Sync Now'), findsNothing);
  });
}
