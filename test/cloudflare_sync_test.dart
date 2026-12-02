@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/database/watch_history_sync_hooks.dart';
import 'package:Mirarr/functions/cloudflare_provider.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/cloudflare_sync_service.dart';
import 'package:Mirarr/services/sync_state_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory simulation of the Cloudflare Worker + D1 table for end-to-end
/// multi-device sync tests.
class _FakeCloudflareWorker {
  _FakeCloudflareWorker({required this.expectedPassword});

  final String expectedPassword;
  bool failNextRequest = false;
  int _serverClock = 10000;

  final Map<String, Map<String, dynamic>> _rows = {};

  int nextServerTime() {
    _serverClock += 10;
    return _serverClock;
  }

  http.Client createClient() {
    return MockClient((request) async {
      if (failNextRequest) {
        failNextRequest = false;
        return http.Response(
          json.encode({'ok': false, 'error': 'Simulated network/server failure'}),
          503,
        );
      }

      final auth = request.headers['Authorization'];
      final b64Pw = request.headers['X-Worker-Password-B64'];
      String? providedPassword;
      if (auth != null && auth.startsWith('Bearer ')) {
        providedPassword = auth.substring(7);
      } else if (b64Pw != null) {
        providedPassword = utf8.decode(base64.decode(b64Pw));
      }
      if (providedPassword != expectedPassword) {
        return http.Response(
          json.encode({'ok': false, 'error': 'Unauthorized: invalid worker password.'}),
          401,
        );
      }

      final path = request.url.path;

      if (request.method == 'GET' && path.endsWith('/status')) {
        final active = _rows.values.where((r) => r['deleted'] == false).length;
        final tombstones = _rows.values.where((r) => r['deleted'] == true).length;
        return http.Response(
          json.encode({
            'ok': true,
            'active_count': active,
            'tombstone_count': tombstones,
            'server_time': nextServerTime(),
          }),
          200,
        );
      }

      if (request.method == 'POST' && path.endsWith('/sync')) {
        final decoded = json.decode(request.body) as Map<String, dynamic>;
        final changes = (decoded['changes'] as List).cast<Map<String, dynamic>>();
        final serverNow = nextServerTime();

        for (final raw in changes) {
          final key = WatchHistorySyncHooks.itemKeyForParts(
            raw['tmdb_id'] as int,
            raw['type'] as String,
            raw['season_number'] as int?,
            raw['episode_number'] as int?,
          );
          final incomingUpdatedAt = raw['updated_at'] as int;
          final existing = _rows[key];
          if (existing != null &&
              (existing['updated_at'] as int) > incomingUpdatedAt) {
            continue;
          }

          final deleted = raw['deleted'] == true;
          if (deleted) {
            _rows[key] = {
              'item_key': key,
              'tmdb_id': raw['tmdb_id'],
              'title': existing?['title'] ?? '',
              'type': raw['type'],
              'poster_path': existing?['poster_path'],
              'watched_at': existing?['watched_at'] ?? 0,
              'season_number': raw['season_number'],
              'episode_number': raw['episode_number'],
              'episode_title': existing?['episode_title'],
              'user_rating': existing?['user_rating'],
              'notes': existing?['notes'],
              'updated_at': incomingUpdatedAt,
              'deleted': true,
              'server_updated_at': serverNow,
            };
          } else {
            _rows[key] = {
              'item_key': key,
              'tmdb_id': raw['tmdb_id'],
              'title': raw['title'],
              'type': raw['type'],
              'poster_path': raw['poster_path'],
              'watched_at': raw['watched_at'],
              'season_number': raw['season_number'],
              'episode_number': raw['episode_number'],
              'episode_title': raw['episode_title'],
              'user_rating': raw['user_rating'],
              'notes': raw['notes'],
              'updated_at': incomingUpdatedAt,
              'deleted': false,
              'server_updated_at': serverNow,
            };
          }
        }

        return http.Response(
          json.encode({
            'ok': true,
            'server_time': serverNow,
            'applied_count': changes.length,
          }),
          200,
        );
      }

      if (request.method == 'GET' && path.endsWith('/items')) {
        final sinceStr = request.url.queryParameters['since'];
        final since = sinceStr != null ? int.parse(sinceStr) : null;
        final limit = int.parse(request.url.queryParameters['limit'] ?? '1000');
        final offset = int.parse(request.url.queryParameters['offset'] ?? '0');

        final serverNow = nextServerTime();
        final matching = _rows.values
            .where((r) =>
                since == null || (r['server_updated_at'] as int) >= since)
            .toList()
          ..sort((a, b) {
            final cmp = (a['server_updated_at'] as int)
                .compareTo(b['server_updated_at'] as int);
            if (cmp != 0) return cmp;
            return (a['item_key'] as String)
                .compareTo(b['item_key'] as String);
          });

        final page = matching.skip(offset).take(limit).toList();
        final hasMore = offset + page.length < matching.length;
        return http.Response(
          json.encode({
            'ok': true,
            'server_time': serverNow,
            'has_more': hasMore,
            'items': page,
          }),
          200,
        );
      }

      return http.Response(json.encode({'ok': false, 'error': 'Not found'}), 404);
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory deviceADir;
  late Directory deviceBDir;
  late Directory activeDir;

  void useDeviceDir(Directory dir) {
    activeDir = dir;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    WatchHistorySyncHooks.onUpserted = null;
    WatchHistorySyncHooks.onDeleted = null;

    deviceADir = Directory.systemTemp.createTempSync('mirarr_sync_a');
    deviceBDir = Directory.systemTemp.createTempSync('mirarr_sync_b');
    activeDir = deviceADir;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => activeDir.path,
    );
  });

  tearDown(() async {
    WatchHistorySyncHooks.onUpserted = null;
    WatchHistorySyncHooks.onDeleted = null;
    await WatchHistoryDatabase().close();
    if (deviceADir.existsSync()) deviceADir.deleteSync(recursive: true);
    if (deviceBDir.existsSync()) deviceBDir.deleteSync(recursive: true);
  });

  test('validates worker URLs and normalizes trailing slashes', () {
    expect(
      CloudflareSyncService.normalizeWorkerUrl(
          ' https://mirarr-sync.user.workers.dev/// '),
      'https://mirarr-sync.user.workers.dev',
    );
    expect(
      CloudflareSyncService.isValidWorkerUrl('https://sync.example.com'),
      isTrue,
    );
    expect(
      CloudflareSyncService.isValidWorkerUrl('http://localhost:8787'),
      isTrue,
    );
    expect(CloudflareSyncService.isValidWorkerUrl('ftp://bad.example.com'), isFalse);
    expect(CloudflareSyncService.isValidWorkerUrl('not a url'), isFalse);
    expect(CloudflareSyncService.isValidWorkerUrl(''), isFalse);
  });

  test('rejects wrong worker password and preserves pending changes', () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'real-password');
    final store = SyncStateStore(InMemorySyncStorage());
    WatchHistorySyncHooks.onUpserted = (items) => store.recordUpserts(items);
    WatchHistorySyncHooks.onDeleted = (items) => store.recordDeletions(items);

    final db = WatchHistoryDatabase();
    await db.addMovieToHistory(
      tmdbId: 603,
      title: 'The Matrix',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(5000),
    );

    final wrongService = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'wrong-password',
      localDb: db,
      client: ApiClient.custom(worker.createClient()),
      stateStore: store,
    );

    final status = await wrongService.getSyncStatus();
    expect(status.authFailed, isTrue);
    expect(status.localCount, 1);

    final failedSync = await wrongService.sync();
    expect(failedSync.success, isFalse);
    expect(failedSync.authFailed, isTrue);
    expect(store.dirtyUpserts, isNotEmpty);

    // Retrying with the right password succeeds and pushes the queued item.
    final okService = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'real-password',
      localDb: db,
      client: ApiClient.custom(worker.createClient()),
      stateStore: store,
    );

    final okSync = await okService.sync();
    expect(okSync.success, isTrue);
    expect(okSync.uploadedCount, 1);
    expect(store.dirtyUpserts, isEmpty);

    final okStatus = await okService.getSyncStatus();
    expect(okStatus.remoteCount, 1);
    expect(okStatus.authFailed, isFalse);
  });

  test('two devices sync additions, updates, and deletions via same worker',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'shared-password');
    final client = ApiClient.custom(worker.createClient());

    final storeA = SyncStateStore(InMemorySyncStorage());
    final storeB = SyncStateStore(InMemorySyncStorage());

    void attachStore(SyncStateStore store) {
      WatchHistorySyncHooks.onUpserted = (items) => store.recordUpserts(items);
      WatchHistorySyncHooks.onDeleted = (items) => store.recordDeletions(items);
    }

    // --- Device A adds a movie and a TV episode and syncs ---
    useDeviceDir(deviceADir);
    attachStore(storeA);
    final dbA = WatchHistoryDatabase();
    await dbA.addMovieToHistory(
      tmdbId: 603,
      title: 'The Matrix',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(1000),
      userRating: 9.0,
    );
    await dbA.addShowToHistory(
      tmdbId: 1396,
      title: 'Breaking Bad',
      seasonNumber: 1,
      episodeNumber: 1,
      episodeTitle: 'Pilot',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(2000),
    );

    final serviceA = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'shared-password',
      localDb: dbA,
      client: client,
      stateStore: storeA,
    );
    final resA1 = await serviceA.sync();
    expect(resA1.success, isTrue);
    expect(resA1.uploadedCount, 2);
    await dbA.close();

    // --- Device B starts empty, syncs, receives both items ---
    useDeviceDir(deviceBDir);
    attachStore(storeB);
    final dbB = WatchHistoryDatabase();
    final serviceB = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'shared-password',
      localDb: dbB,
      client: client,
      stateStore: storeB,
    );

    final resB1 = await serviceB.sync();
    expect(resB1.success, isTrue);
    expect(resB1.downloadedCount, 2);
    final bItems1 = await dbB.getAllWatchHistory();
    expect(bItems1, hasLength(2));

    // Device B updates Matrix rating, adds Dune, and deletes Breaking Bad ep 1
    await dbB.addMovieToHistory(
      tmdbId: 603,
      title: 'The Matrix',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(3000),
      userRating: 10.0,
      notes: 'Masterpiece',
    );
    await dbB.addMovieToHistory(
      tmdbId: 438631,
      title: 'Dune',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(3500),
    );
    final bbEp = (await dbB.getWatchHistoryByTmdbId(1396, 'tv')).single;
    await dbB.deleteWatchHistoryItem(bbEp.id!);
    // Give async hook microtask a moment to record in storeB
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final resB2 = await serviceB.sync();
    expect(resB2.success, isTrue);
    expect(resB2.uploadedCount, 3);
    await dbB.close();

    // --- Device A syncs again: receives Dune, Matrix update, and deletion ---
    useDeviceDir(deviceADir);
    attachStore(storeA);
    final dbA2 = WatchHistoryDatabase();
    final serviceA2 = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'shared-password',
      localDb: dbA2,
      client: client,
      stateStore: storeA,
    );

    final resA2 = await serviceA2.sync();
    expect(resA2.success, isTrue);
    expect(resA2.deletedLocallyCount, 1);
    expect(resA2.downloadedCount, 2);

    final aFinal = await dbA2.getAllWatchHistory();
    expect(aFinal.map((e) => e.title), unorderedEquals(['The Matrix', 'Dune']));
    final matrixA = aFinal.firstWhere((e) => e.tmdbId == 603);
    expect(matrixA.userRating, 10.0);
    expect(matrixA.notes, 'Masterpiece');
    expect(await dbA2.getWatchHistoryByTmdbId(1396, 'tv'), isEmpty);
  });

  test('offline delete followed by re-add stays active and syncs cleanly',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pw');
    final store = SyncStateStore(InMemorySyncStorage());
    WatchHistorySyncHooks.onUpserted =
        (items) => store.recordUpserts(items, timestampMs: 2000);
    WatchHistorySyncHooks.onDeleted =
        (items) => store.recordDeletions(items, timestampMs: 1500);

    final db = WatchHistoryDatabase();
    final id = await db.addMovieToHistory(
      tmdbId: 27205,
      title: 'Inception',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(1000),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // Delete while offline
    worker.failNextRequest = true;
    await db.deleteWatchHistoryItem(id);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(store.pendingDeletions, isNotEmpty);

    // Re-add before sync succeeds
    await db.addMovieToHistory(
      tmdbId: 27205,
      title: 'Inception',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(2000),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(store.pendingDeletions, isEmpty);
    expect(store.dirtyUpserts, isNotEmpty);

    final service = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pw',
      localDb: db,
      client: ApiClient.custom(worker.createClient()),
      stateStore: store,
    );

    // First sync attempt fails (503) -> dirty state preserved
    final failRes = await service.sync();
    expect(failRes.success, isFalse);
    expect(store.dirtyUpserts, isNotEmpty);

    // Second sync succeeds
    final okRes = await service.sync();
    expect(okRes.success, isTrue);
    expect((await service.getSyncStatus()).remoteCount, 1);
  });

  test('forceUpload overwrites remote and forceDownload merges active items',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pw');
    final client = ApiClient.custom(worker.createClient());
    final storeA = SyncStateStore(InMemorySyncStorage());
    final storeB = SyncStateStore(InMemorySyncStorage());

    // Push Movie 1 & Movie 2 from Device A
    useDeviceDir(deviceADir);
    final dbA = WatchHistoryDatabase();
    await dbA.addMovieToHistory(tmdbId: 1, title: 'Movie 1');
    await dbA.addMovieToHistory(tmdbId: 2, title: 'Movie 2');

    final serviceA = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pw',
      localDb: dbA,
      client: client,
      stateStore: storeA,
    );
    expect((await serviceA.sync()).success, isTrue);
    await dbA.close();

    // Device B only has Movie 3 and force-uploads -> remote should only have Movie 3
    useDeviceDir(deviceBDir);
    final dbB = WatchHistoryDatabase();
    await dbB.addMovieToHistory(tmdbId: 3, title: 'Movie 3');
    final serviceB = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pw',
      localDb: dbB,
      client: client,
      stateStore: storeB,
    );
    final uploadRes = await serviceB.forceUpload();
    expect(uploadRes.success, isTrue);
    expect((await serviceB.getSyncStatus()).remoteCount, 1);
    await dbB.close();

    // Device A (still has Movie 1 & 2) force-downloads -> keeps Movie 1 & 2 AND gets Movie 3
    useDeviceDir(deviceADir);
    final dbA2 = WatchHistoryDatabase();
    final serviceA2 = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pw',
      localDb: dbA2,
      client: client,
      stateStore: storeA,
    );
    final dlRes = await serviceA2.forceDownload();
    expect(dlRes.success, isTrue);
    expect(dlRes.downloadedCount, 1);
    expect(
      (await dbA2.getAllWatchHistory()).map((e) => e.title),
      unorderedEquals(['Movie 1', 'Movie 2', 'Movie 3']),
    );
  });

  test('CloudflareProvider persists config, syncs, and resets on clear/restore',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pw');
    final provider = CloudflareProvider(
      stateStore: SyncStateStore(InMemorySyncStorage()),
      localDb: WatchHistoryDatabase(),
      client: ApiClient.custom(worker.createClient()),
    );

    await provider.loadConfig();
    expect(provider.isConfigured, isFalse);

    await provider.setConfig(
      'https://mirarr-sync.example.workers.dev/',
      'pw',
    );
    expect(provider.isConfigured, isTrue);
    expect(provider.workerUrl, 'https://mirarr-sync.example.workers.dev');

    // Reload into a fresh provider instance to verify SharedPreferences persistence
    final reloaded = CloudflareProvider(
      stateStore: SyncStateStore(InMemorySyncStorage()),
      localDb: WatchHistoryDatabase(),
      client: ApiClient.custom(worker.createClient()),
    );
    await reloaded.loadConfig();
    expect(reloaded.isConfigured, isTrue);
    expect(reloaded.workerUrl, 'https://mirarr-sync.example.workers.dev');
    expect(reloaded.password, 'pw');

    await WatchHistoryDatabase().addMovieToHistory(tmdbId: 99, title: 'Memento');
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final result = await reloaded.syncNow();
    expect(result.success, isTrue);
    expect(reloaded.lastSyncAt, isNotNull);

    await reloaded.clearConfig();
    expect(reloaded.isConfigured, isFalse);
    expect(reloaded.workerUrl, isNull);
    expect(reloaded.password, isNull);

    provider.dispose();
    reloaded.dispose();
  });

  test('switching Worker URL via intermediate null clears stale sync state',
      () async {
    final workerA = _FakeCloudflareWorker(expectedPassword: 'pw');
    final workerB = _FakeCloudflareWorker(expectedPassword: 'pw');
    var activeWorker = workerA;

    final routingClient = ApiClient.custom(MockClient((request) {
      if (request.url.host.contains('worker-b')) {
        activeWorker = workerB;
      } else {
        activeWorker = workerA;
      }
      return activeWorker.createClient().send(
            http.Request(request.method, request.url)
              ..headers.addAll(request.headers)
              ..body = request.body,
          ).then(http.Response.fromStream);
    }));

    final store = SyncStateStore(InMemorySyncStorage());
    final db = WatchHistoryDatabase();
    await db.addMovieToHistory(tmdbId: 603, title: 'The Matrix');

    final provider = CloudflareProvider(
      stateStore: store,
      localDb: db,
      client: routingClient,
    );
    await provider.loadConfig();

    await provider.setConfig('https://worker-a.example.workers.dev', 'pw');
    expect((await provider.syncNow()).success, isTrue);
    expect(store.lastServerSync, isNotNull);

    // Clear via setConfig(null, null), then point at Worker B
    await provider.setConfig(null, null);
    expect(store.lastServerSync, isNull);

    await provider.setConfig('https://worker-b.example.workers.dev', 'pw');
    final syncB = await provider.syncNow();
    expect(syncB.success, isTrue);
    // Worker B must receive The Matrix as an initial upload
    expect(syncB.uploadedCount, 1);

    provider.dispose();
  });

  test('SyncStateStore keeps timestamps monotonic past remote/known clock skew',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pw');
    final store = SyncStateStore(InMemorySyncStorage());
    WatchHistorySyncHooks.onUpserted = (items) => store.recordUpserts(items);
    WatchHistorySyncHooks.onDeleted = (items) => store.recordDeletions(items);

    final db = WatchHistoryDatabase();
    final futureTs = DateTime.now().millisecondsSinceEpoch + 600000;

    // Seed remote with a movie whose updated_at is 10 minutes in the future
    final client = ApiClient.custom(worker.createClient());
    await client.post(
      Uri.parse('https://mirarr-sync.example.workers.dev/sync'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer pw',
      },
      body: json.encode({
        'changes': [
          {
            'tmdb_id': 603,
            'title': 'The Matrix',
            'type': 'movie',
            'watched_at': 1000,
            'updated_at': futureTs,
            'deleted': false,
          }
        ],
      }),
    );

    final service = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pw',
      localDb: db,
      client: client,
      stateStore: store,
    );
    expect((await service.sync()).downloadedCount, 1);

    // Delete locally -> monotonic timestamp must exceed futureTs so Worker accepts it
    final item = (await db.getWatchHistoryByTmdbId(603, 'movie')).single;
    await db.deleteWatchHistoryItem(item.id!);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final deleteSync = await service.sync();
    expect(deleteSync.success, isTrue);
    expect(deleteSync.uploadedCount, 1);
    expect((await service.getSyncStatus()).remoteCount, 0);
    expect(await db.getAllWatchHistory(), isEmpty);
  });

  test('forceDownload clears stale pendingDeletions so restored items stay',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pw');
    final client = ApiClient.custom(worker.createClient());
    final store = SyncStateStore(InMemorySyncStorage());
    WatchHistorySyncHooks.onUpserted = (items) => store.recordUpserts(items);
    WatchHistorySyncHooks.onDeleted = (items) => store.recordDeletions(items);

    final db = WatchHistoryDatabase();
    final service = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pw',
      localDb: db,
      client: client,
      stateStore: store,
    );

    final id = await db.addMovieToHistory(tmdbId: 603, title: 'The Matrix');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect((await service.sync()).success, isTrue);

    // Delete locally offline -> pendingDeletions has Matrix
    await db.deleteWatchHistoryItem(id);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(store.pendingDeletions, isNotEmpty);

    // User chooses Force Download -> restores Matrix and clears pendingDeletion
    final dlRes = await service.forceDownload();
    expect(dlRes.success, isTrue);
    expect(dlRes.downloadedCount, 1);
    expect(store.pendingDeletions, isEmpty);

    // Subsequent sync must NOT wipe Matrix from remote
    final nextSync = await service.sync();
    expect(nextSync.success, isTrue);
    expect(nextSync.uploadedCount, 0);
    expect((await service.getSyncStatus()).remoteCount, 1);
  });

  test('CloudflareProvider serializes concurrent syncNow and forceUpload',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pw');
    final db = WatchHistoryDatabase();
    await db.addMovieToHistory(tmdbId: 1, title: 'Movie 1');

    int activeRequests = 0;
    int maxConcurrent = 0;
    final innerClient = worker.createClient();
    final trackingClient = ApiClient.custom(MockClient((request) async {
      activeRequests++;
      if (activeRequests > maxConcurrent) {
        maxConcurrent = activeRequests;
      }
      try {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final streamed = await innerClient.send(
          http.Request(request.method, request.url)
            ..headers.addAll(request.headers)
            ..body = request.body,
        );
        return await http.Response.fromStream(streamed);
      } finally {
        activeRequests--;
      }
    }));

    final provider = CloudflareProvider(
      stateStore: SyncStateStore(InMemorySyncStorage()),
      localDb: db,
      client: trackingClient,
    );
    await provider.loadConfig();
    await provider.setConfig('https://mirarr-sync.example.workers.dev', 'pw');

    final f1 = provider.syncNow();
    final f2 = provider.forceUpload();
    final f3 = provider.forceDownload();
    final results = await Future.wait([f1, f2, f3]);

    expect(results.every((r) => r.success), isTrue);
    expect(maxConcurrent, 1);
    provider.dispose();
  });

  test('supports non-ASCII UTF-8 passwords and handles non-JSON 200 responses',
      () async {
    final worker = _FakeCloudflareWorker(expectedPassword: 'pässwörd-🔐');
    final db = WatchHistoryDatabase();
    await db.addMovieToHistory(tmdbId: 603, title: 'The Matrix');

    final utf8Service = CloudflareSyncService(
      workerUrl: 'https://mirarr-sync.example.workers.dev',
      password: 'pässwörd-🔐',
      localDb: db,
      client: ApiClient.custom(worker.createClient()),
      stateStore: SyncStateStore(InMemorySyncStorage()),
    );
    final status = await utf8Service.getSyncStatus();
    expect(status.isReachable, isTrue);
    expect(status.authFailed, isFalse);
    expect((await utf8Service.sync()).uploadedCount, 1);

    final htmlClient = ApiClient.custom(
      MockClient((_) async => http.Response('<html>Not a worker</html>', 200)),
    );
    final htmlService = CloudflareSyncService(
      workerUrl: 'https://example.com',
      password: 'pw',
      localDb: db,
      client: htmlClient,
      stateStore: SyncStateStore(InMemorySyncStorage()),
    );
    final htmlStatus = await htmlService.getSyncStatus();
    expect(htmlStatus.errorMessage, contains('Unexpected response'));
    final htmlSync = await htmlService.sync();
    expect(htmlSync.success, isFalse);
    expect(htmlSync.errorMessage, contains('Unexpected response'));
  });
}
