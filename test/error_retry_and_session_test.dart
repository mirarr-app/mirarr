@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/functions/regionprovider_class.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:Mirarr/moviesPage/UI/movie_result.dart';
import 'package:Mirarr/moviesPage/functions/check_availability.dart';
import 'package:Mirarr/moviesPage/mainPage.dart';
import 'package:Mirarr/seriesPage/seriesPage.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/session_store.dart';
import 'package:Mirarr/widgets/async_error_retry.dart';
import 'package:Mirarr/widgets/m3_expressive_spinner.dart';
import 'package:Mirarr/widgets/profile.dart';
import 'package:Mirarr/widgets/search_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyWatchHistoryDatabase implements WatchHistoryDatabase {
  @override
  Future<List<WatchHistoryItem>> getWatchedMovies() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapWithRegion(Widget child) {
  return ChangeNotifierProvider(
    create: (_) => RegionProvider('worldwide'),
    child: MaterialApp(home: child),
  );
}

void main() {
  late Directory hiveDir;
  late Box profileTestBox;

  setUpAll(() async {
    hiveDir = Directory.systemTemp.createTempSync('mirarr_session_test');
    Hive.init(hiveDir.path);
    profileTestBox = await Hive.openBox('profileTestSessionBox');
  });

  tearDownAll(() {
    if (hiveDir.existsSync()) {
      try {
        hiveDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=test_api_key\n');
  });

  group('SessionStore', () {
    test('returns null when box is closed or missing keys, and clears both keys',
        () async {
      expect(SessionStore.getSession(), isNull);

      final box = await Hive.openBox('testSessionBox1');
      expect(SessionStore.getSession(box), isNull);

      await box.put('sessionData', 'sess_only');
      expect(SessionStore.getSession(box), isNull);

      await SessionStore.saveSession(
        sessionId: 'sess_123',
        accountId: 'acc_456',
        box: box,
      );
      final session = SessionStore.getSession(box);
      expect(session, isNotNull);
      expect(session!.sessionId, 'sess_123');
      expect(session.accountId, 'acc_456');

      await SessionStore.clearSession(box);
      expect(SessionStore.getSessionId(box), isNull);
      expect(SessionStore.getAccountId(box), isNull);
      expect(SessionStore.getSession(box), isNull);

      await box.close();
    });
  });

  group('formatNetworkError & AsyncErrorRetry', () {
    test('formats timeout and socket errors cleanly', () {
      expect(
        formatNetworkError(TimeoutException('timed out')),
        'Request timed out. Please try again.',
      );
      expect(
        formatNetworkError(const SocketException('no route')),
        'Could not connect. Check your internet connection and try again.',
      );
    });

    testWidgets('AsyncErrorRetry triggers onRetry in both modes',
        (WidgetTester tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                AsyncErrorRetry(
                  message: 'Full error',
                  onRetry: () => taps++,
                ),
                AsyncErrorRetry(
                  compact: true,
                  message: 'Compact error',
                  onRetry: () => taps++,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Full error'), findsOneWidget);
      expect(find.text('Compact error'), findsOneWidget);

      await tester.tap(find.text('Try Again').first);
      await tester.tap(find.text('Try Again').last);
      expect(taps, 2);
    });
  });

  group('SearchScreen loading and error recovery', () {
    testWidgets('shows spinner while typing/searching and retries after error',
        (WidgetTester tester) async {
      var shouldFail = true;
      final client = ApiClient.custom(
        MockClient((request) async {
          if (shouldFail) {
            throw const SocketException('offline');
          }
          if (request.url.path.contains('search/movie')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'id': 42,
                    'title': 'Inception',
                    'release_date': '2010-07-16',
                    'poster_path': '',
                    'overview': 'Dream heist',
                    'backdrop_path': '',
                    'vote_average': 8.4,
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'results': []}), 200);
        }),
      );

      await tester.pumpWidget(_wrapWithRegion(SearchScreen(client: client)));
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Inception');
      await tester.pump();

      // Immediately after typing, loading spinner is shown instead of "No results found".
      expect(find.byType(M3ExpressiveSpinner), findsOneWidget);
      expect(find.textContaining('No results found'), findsNothing);

      // Advance past debounce (500ms) and let request fail.
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();

      expect(find.text('Try Again'), findsOneWidget);
      expect(find.textContaining('No results found'), findsNothing);

      // Recover on retry.
      shouldFail = false;
      await tester.tap(find.text('Try Again'));
      await tester.pump();
      await tester.pump();

      expect(
        find.descendant(
          of: find.byType(MovieSearchResult),
          matching: find.text('Inception'),
        ),
        findsOneWidget,
      );
      expect(find.text('Try Again'), findsNothing);
    });
  });

  group('Home feeds error and retry', () {
    testWidgets('MovieSearchScreen shows error state and recovers on retry',
        (WidgetTester tester) async {
      var shouldFail = true;
      final client = ApiClient.custom(
        MockClient((request) async {
          if (shouldFail) {
            return http.Response('Server error', 500);
          }
          if (request.url.path.contains('genre/movie/list')) {
            return http.Response(jsonEncode({'genres': []}), 200);
          }
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'id': 10,
                  'title': 'Dune',
                  'release_date': '2021-10-22',
                  'poster_path': '',
                  'overview': 'Arrakis',
                  'vote_average': 8.0,
                },
              ],
            }),
            200,
          );
        }),
      );

      await tester.pumpWidget(
        _wrapWithRegion(
          MovieSearchScreen(
            client: client,
            database: _EmptyWatchHistoryDatabase(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Try Again'), findsOneWidget);

      shouldFail = false;
      await tester.tap(find.text('Try Again'));
      await tester.pumpAndSettle();

      expect(find.text('Dune'), findsAtLeastNWidgets(1));
      expect(find.text('Genre Placeholder 1'), findsNothing);
      expect(find.text('Try Again'), findsNothing);
    });

    testWidgets('SerieSearchScreen shows error state and recovers on retry',
        (WidgetTester tester) async {
      var shouldFail = true;
      final client = ApiClient.custom(
        MockClient((request) async {
          if (shouldFail) {
            return http.Response('Server error', 500);
          }
          if (request.url.path.contains('genre/tv/list')) {
            return http.Response(jsonEncode({'genres': []}), 200);
          }
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'id': 99,
                  'name': 'Severance',
                  'poster_path': '',
                  'overview': 'Lumon',
                  'vote_average': 8.7,
                },
              ],
            }),
            200,
          );
        }),
      );

      await tester.pumpWidget(
        _wrapWithRegion(SerieSearchScreen(client: client)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Try Again'), findsOneWidget);

      shouldFail = false;
      await tester.tap(find.text('Try Again'));
      await tester.pumpAndSettle();

      expect(find.text('Severance'), findsAtLeastNWidgets(1));
      expect(find.text('Genre Placeholder 1'), findsNothing);
      expect(find.text('Try Again'), findsNothing);
    });
  });

  group('ProfilePage error retry & logout cleanup', () {
    testWidgets('shows retry banner on failure, recovers, and clears session on logout',
        (WidgetTester tester) async {
      seedAvailabilityCache(77, 'worldwide', false);
      await tester.runAsync(() async {
        await SessionStore.saveSession(
          sessionId: 'sess_abc',
          accountId: '123',
          box: profileTestBox,
        );
      });

      var shouldFail = true;
      final client = ApiClient.custom(
        MockClient((request) async {
          if (shouldFail) {
            return http.Response('Service unavailable', 503);
          }
          if (request.url.path.endsWith('/account')) {
            return http.Response(jsonEncode({'username': 'parsa'}), 200);
          }
          if (request.url.path.endsWith('/watchlist/movies')) {
            return http.Response(
              jsonEncode({
                'page': 1,
                'total_pages': 1,
                'results': [
                  {
                    'id': 77,
                    'title': 'Interstellar',
                    'release_date': '2014-11-07',
                    'poster_path': '',
                    'overview': 'Space',
                    'vote_average': 8.6,
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'page': 1, 'total_pages': 1, 'results': []}),
            200,
          );
        }),
      );

      await tester.pumpWidget(
        _wrapWithRegion(
          ProfilePage(client: client, sessionBox: profileTestBox),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Failed fetch shows retry banner.
      expect(find.text('Try Again'), findsOneWidget);

      // Retry succeeds and renders account + movie watchlist.
      shouldFail = false;
      await tester.tap(find.text('Try Again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('parsa'), findsOneWidget);
      expect(find.text('Interstellar'), findsOneWidget);
      expect(find.text('Try Again'), findsNothing);

      // Logout clears both sessionData and accountId and wipes cached items.
      await tester.tap(find.text('Logout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, 'Logout'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(SessionStore.getSessionId(profileTestBox), isNull);
      expect(SessionStore.getAccountId(profileTestBox), isNull);
      expect(find.text('Interstellar'), findsNothing);
      expect(find.text('parsa'), findsNothing);
    });
  });
}
