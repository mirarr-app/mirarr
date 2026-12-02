import 'dart:convert';
import 'dart:math' as math;

import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/database/watch_history_sync_hooks.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/sync_state_store.dart';
import 'package:flutter/foundation.dart' show debugPrint;

class SyncStatusResult {
  final int localCount;
  final int remoteCount;
  final int tombstoneCount;
  final bool isConfigured;
  final bool isReachable;
  final bool authFailed;
  final String? errorMessage;
  final int? serverTime;

  const SyncStatusResult({
    required this.localCount,
    required this.remoteCount,
    this.tombstoneCount = 0,
    required this.isConfigured,
    required this.isReachable,
    this.authFailed = false,
    this.errorMessage,
    this.serverTime,
  });

  Map<String, dynamic> toMap() => {
        'local_count': localCount,
        'remote_count': remoteCount,
        'tombstone_count': tombstoneCount,
        'is_configured': isConfigured,
        'is_reachable': isReachable,
        'auth_failed': authFailed,
        'error_message': errorMessage,
        'server_time': serverTime,
      };
}

class SyncResult {
  final bool success;
  final bool authFailed;
  final String? errorMessage;
  final int uploadedCount;
  final int downloadedCount;
  final int deletedLocallyCount;

  const SyncResult({
    required this.success,
    this.authFailed = false,
    this.errorMessage,
    this.uploadedCount = 0,
    this.downloadedCount = 0,
    this.deletedLocallyCount = 0,
  });

  bool get didModifyLocal => downloadedCount > 0 || deletedLocallyCount > 0;
}

class _RemoteWatchItem {
  final String itemKey;
  final int tmdbId;
  final String title;
  final String type;
  final String? posterPath;
  final int watchedAtMs;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? episodeTitle;
  final double? userRating;
  final String? notes;
  final int updatedAt;
  final bool deleted;

  const _RemoteWatchItem({
    required this.itemKey,
    required this.tmdbId,
    required this.title,
    required this.type,
    required this.posterPath,
    required this.watchedAtMs,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.episodeTitle,
    required this.userRating,
    required this.notes,
    required this.updatedAt,
    required this.deleted,
  });

  static int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static double? _asDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static _RemoteWatchItem? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final tmdbId = _asInt(raw['tmdb_id']);
    final type = raw['type'];
    final updatedAt = _asInt(raw['updated_at']);
    if (tmdbId == null || type is! String || updatedAt == null) {
      return null;
    }
    final seasonNumber = _asInt(raw['season_number']);
    final episodeNumber = _asInt(raw['episode_number']);
    final deleted = raw['deleted'] == true || raw['deleted'] == 1;
    final itemKey = (raw['item_key'] is String && (raw['item_key'] as String).isNotEmpty)
        ? raw['item_key'] as String
        : WatchHistorySyncHooks.itemKeyForParts(
            tmdbId,
            type,
            seasonNumber,
            episodeNumber,
          );

    return _RemoteWatchItem(
      itemKey: itemKey,
      tmdbId: tmdbId,
      title: (raw['title'] as String?) ?? '',
      type: type,
      posterPath: raw['poster_path'] as String?,
      watchedAtMs: _asInt(raw['watched_at']) ?? 0,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      episodeTitle: raw['episode_title'] as String?,
      userRating: _asDouble(raw['user_rating']),
      notes: raw['notes'] as String?,
      updatedAt: updatedAt,
      deleted: deleted,
    );
  }

  WatchHistoryItem toWatchHistoryItem() {
    return WatchHistoryItem(
      tmdbId: tmdbId,
      title: title,
      type: type,
      posterPath: posterPath,
      watchedAt: DateTime.fromMillisecondsSinceEpoch(watchedAtMs),
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      episodeTitle: episodeTitle,
      userRating: userRating,
      notes: notes,
    );
  }
}

class CloudflareSyncService {
  static const int _pushChunkSize = 200;
  static const int _pullPageSize = 1000;
  static const Duration _requestTimeout = Duration(seconds: 30);

  final String _workerUrl;
  final String _password;
  final WatchHistoryDatabase _localDb;
  final ApiClient _client;
  final SyncStateStore _stateStore;

  CloudflareSyncService({
    required String workerUrl,
    required String password,
    WatchHistoryDatabase? localDb,
    ApiClient? client,
    SyncStateStore? stateStore,
  })  : _workerUrl = normalizeWorkerUrl(workerUrl),
        _password = password,
        _localDb = localDb ?? WatchHistoryDatabase(),
        _client = client ?? apiClient,
        _stateStore = stateStore ?? SyncStateStore();

  static String normalizeWorkerUrl(String url) {
    return url.trim().replaceAll(RegExp(r'/+$'), '');
  }

  static bool isValidWorkerUrl(String url) {
    final normalized = normalizeWorkerUrl(url);
    if (normalized.isEmpty) return false;
    final uri = Uri.tryParse(normalized);
    if (uri == null) return false;
    return (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;
  }

  static bool hasInvalidControlChars(String value) {
    for (final code in value.codeUnits) {
      if (code == 0x0A || code == 0x0D || code == 0x00) {
        return true;
      }
    }
    return false;
  }

  static bool _isPrintableAscii(String value) {
    for (final code in value.codeUnits) {
      if (code < 0x20 || code > 0x7E) {
        return false;
      }
    }
    return true;
  }

  bool get isConfigured =>
      isValidWorkerUrl(_workerUrl) &&
      _password.isNotEmpty &&
      !hasInvalidControlChars(_password);

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_isPrintableAscii(_password))
          'Authorization': 'Bearer $_password'
        else
          'X-Worker-Password-B64': base64.encode(utf8.encode(_password)),
      };

  Map<String, dynamic>? _decodeJsonObject(String body) {
    try {
      final decoded = json.decode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  Uri _endpoint(String path, [Map<String, String>? queryParameters]) {
    final base = Uri.parse('$_workerUrl$path');
    if (queryParameters == null || queryParameters.isEmpty) {
      return base;
    }
    return base.replace(queryParameters: queryParameters);
  }

  String _extractErrorMessage(String body, int statusCode) {
    try {
      final decoded = json.decode(body);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {}
    return 'Request failed with HTTP $statusCode.';
  }

  Future<SyncStatusResult> getSyncStatus() async {
    int localCount = 0;
    try {
      localCount = await _localDb.getWatchHistoryCount();
    } catch (e) {
      debugPrint('Error reading local watch history count: $e');
    }

    if (!isConfigured) {
      return SyncStatusResult(
        localCount: localCount,
        remoteCount: 0,
        isConfigured: false,
        isReachable: false,
        errorMessage: 'Cloudflare Worker is not configured.',
      );
    }

    try {
      final response = await _client.get(
        _endpoint('/status'),
        headers: _headers,
        timeout: const Duration(seconds: 15),
      );

      if (response.statusCode == 401) {
        return SyncStatusResult(
          localCount: localCount,
          remoteCount: 0,
          isConfigured: true,
          isReachable: true,
          authFailed: true,
          errorMessage: 'Invalid worker password.',
        );
      }

      if (response.statusCode != 200) {
        return SyncStatusResult(
          localCount: localCount,
          remoteCount: 0,
          isConfigured: true,
          isReachable: true,
          errorMessage: _extractErrorMessage(response.body, response.statusCode),
        );
      }

      final decoded = _decodeJsonObject(response.body);
      if (decoded == null || decoded['ok'] != true) {
        return SyncStatusResult(
          localCount: localCount,
          remoteCount: 0,
          isConfigured: true,
          isReachable: true,
          errorMessage: 'Unexpected response from Cloudflare Worker.',
        );
      }
      return SyncStatusResult(
        localCount: localCount,
        remoteCount: (decoded['active_count'] as num?)?.toInt() ?? 0,
        tombstoneCount: (decoded['tombstone_count'] as num?)?.toInt() ?? 0,
        isConfigured: true,
        isReachable: true,
        serverTime: (decoded['server_time'] as num?)?.toInt(),
      );
    } catch (e) {
      debugPrint('Error getting Cloudflare sync status: $e');
      return SyncStatusResult(
        localCount: localCount,
        remoteCount: 0,
        isConfigured: true,
        isReachable: false,
        errorMessage: 'Could not reach Cloudflare Worker: $e',
      );
    }
  }

  Future<SyncResult> sync() async {
    if (!isConfigured) {
      return const SyncResult(
        success: false,
        errorMessage: 'Cloudflare Worker URL and password are required.',
      );
    }

    try {
      await _stateStore.load();

      final isInitialSync = _stateStore.lastServerSync == null;
      final dirtySnapshot = Map<String, int>.from(_stateStore.dirtyUpserts);
      final deletionsSnapshot =
          Map<String, PendingDeletion>.from(_stateStore.pendingDeletions);

      final localItems = await _localDb.getAllWatchHistory();
      final localByKey = <String, WatchHistoryItem>{
        for (final item in localItems) WatchHistorySyncHooks.itemKey(item): item,
      };

      final changesToPush = <Map<String, dynamic>>[];
      final pushedUpserts = <String, int>{};
      final pushedDeletions = <String, int>{};
      final orphanDirtyUpserts = <String, int>{};

      if (isInitialSync) {
        for (final entry in localByKey.entries) {
          if (deletionsSnapshot.containsKey(entry.key)) continue;
          final updatedAt = dirtySnapshot[entry.key] ??
              _stateStore.knownUpdatedAt[entry.key] ??
              entry.value.watchedAt.millisecondsSinceEpoch;
          pushedUpserts[entry.key] = updatedAt;
          changesToPush.add(_toActivePayload(entry.value, updatedAt));
        }
        for (final entry in dirtySnapshot.entries) {
          if (!localByKey.containsKey(entry.key)) {
            orphanDirtyUpserts[entry.key] = entry.value;
          }
        }
      } else {
        for (final entry in dirtySnapshot.entries) {
          final item = localByKey[entry.key];
          if (item == null) {
            orphanDirtyUpserts[entry.key] = entry.value;
            continue;
          }
          pushedUpserts[entry.key] = entry.value;
          changesToPush.add(_toActivePayload(item, entry.value));
        }
      }

      for (final deletion in deletionsSnapshot.values) {
        pushedDeletions[deletion.key] = deletion.deletedAt;
        changesToPush.add({
          'tmdb_id': deletion.tmdbId,
          'type': deletion.type,
          'season_number': deletion.seasonNumber,
          'episode_number': deletion.episodeNumber,
          'updated_at': deletion.deletedAt,
          'deleted': true,
        });
      }

      if (changesToPush.isNotEmpty) {
        final pushFailure = await _pushChanges(changesToPush);
        if (pushFailure != null) {
          return pushFailure;
        }
      }

      final pullResult = await _pullItems(since: _stateStore.lastServerSync);
      if (pullResult.error != null) {
        return pullResult.error!;
      }

      final currentLocalItems = await _localDb.getAllWatchHistory();
      final currentLocalByKey = <String, WatchHistoryItem>{
        for (final item in currentLocalItems)
          WatchHistorySyncHooks.itemKey(item): item,
      };

      final toUpsert = <WatchHistoryItem>[];
      final idsToDelete = <int>[];
      final appliedRemoteTimestamps = <String, int>{};

      for (final remote in pullResult.items) {
        final key = remote.itemKey;
        final liveDirtyTs = _stateStore.dirtyUpserts[key];
        final livePendingDel = _stateStore.pendingDeletions[key];
        final localItem = currentLocalByKey[key];
        final localKnownTs = liveDirtyTs ??
            _stateStore.knownUpdatedAt[key] ??
            localItem?.watchedAt.millisecondsSinceEpoch ??
            0;

        if (remote.deleted) {
          // If a newer local edit happened while sync was in-flight, keep it.
          final editedAfterDelete = liveDirtyTs != null &&
              (!pushedUpserts.containsKey(key) ||
                  liveDirtyTs > (pushedUpserts[key] ?? 0)) &&
              liveDirtyTs > remote.updatedAt;
          if (editedAfterDelete) continue;

          if (localItem?.id != null && remote.updatedAt >= localKnownTs) {
            idsToDelete.add(localItem!.id!);
          }
          appliedRemoteTimestamps[key] = remote.updatedAt;
          continue;
        }

        // If a newer local deletion happened while sync was in-flight, keep deleted.
        final deletedAfterRemote = livePendingDel != null &&
            (!pushedDeletions.containsKey(key) ||
                livePendingDel.deletedAt > (pushedDeletions[key] ?? 0)) &&
            livePendingDel.deletedAt > remote.updatedAt;
        if (deletedAfterRemote) continue;

        final remoteWatchItem = remote.toWatchHistoryItem();
        if (localItem == null) {
          toUpsert.add(remoteWatchItem);
          appliedRemoteTimestamps[key] = remote.updatedAt;
        } else if (remote.updatedAt >= localKnownTs) {
          if (_itemsDiffer(localItem, remoteWatchItem)) {
            toUpsert.add(remoteWatchItem);
          }
          appliedRemoteTimestamps[key] = remote.updatedAt;
        }
      }

      if (idsToDelete.isNotEmpty) {
        await _localDb.deleteWatchHistoryItemsBatch(idsToDelete, trackSync: false);
      }
      if (toUpsert.isNotEmpty) {
        await _localDb.importWatchHistory(toUpsert, trackSync: false);
      }

      await _stateStore.markSyncCompleted(
        serverTime: pullResult.serverTime,
        pushedUpserts: pushedUpserts,
        pushedDeletions: pushedDeletions,
        appliedRemoteTimestamps: appliedRemoteTimestamps,
        dropDirtyUpsertsUpTo: orphanDirtyUpserts,
      );

      return SyncResult(
        success: true,
        uploadedCount: changesToPush.length,
        downloadedCount: toUpsert.length,
        deletedLocallyCount: idsToDelete.length,
      );
    } catch (e) {
      debugPrint('Error during Cloudflare two-way sync: $e');
      return SyncResult(
        success: false,
        errorMessage: 'Sync failed: $e',
      );
    }
  }

  Future<SyncResult> forceUpload() async {
    if (!isConfigured) {
      return const SyncResult(
        success: false,
        errorMessage: 'Cloudflare Worker URL and password are required.',
      );
    }

    try {
      await _stateStore.load();
      final dirtySnapshot = Map<String, int>.from(_stateStore.dirtyUpserts);
      final deletionsSnapshot =
          Map<String, PendingDeletion>.from(_stateStore.pendingDeletions);

      final pullResult = await _pullItems(since: null);
      if (pullResult.error != null) {
        return pullResult.error!;
      }

      final localItems = await _localDb.getAllWatchHistory();
      final localByKey = <String, WatchHistoryItem>{
        for (final item in localItems) WatchHistorySyncHooks.itemKey(item): item,
      };

      int maxRemoteTs = 0;
      for (final remote in pullResult.items) {
        if (remote.updatedAt > maxRemoteTs) {
          maxRemoteTs = remote.updatedAt;
        }
      }

      final uploadTs = math.max(
        DateTime.now().millisecondsSinceEpoch,
        maxRemoteTs + 1,
      );

      final changes = <Map<String, dynamic>>[];
      final pushedUpserts = <String, int>{};
      final pushedDeletions = <String, int>{};

      for (final entry in localByKey.entries) {
        pushedUpserts[entry.key] = uploadTs;
        changes.add(_toActivePayload(entry.value, uploadTs));
      }

      for (final remote in pullResult.items) {
        if (!remote.deleted && !localByKey.containsKey(remote.itemKey)) {
          pushedDeletions[remote.itemKey] = uploadTs;
          changes.add({
            'tmdb_id': remote.tmdbId,
            'type': remote.type,
            'season_number': remote.seasonNumber,
            'episode_number': remote.episodeNumber,
            'updated_at': uploadTs,
            'deleted': true,
          });
        }
      }

      int serverTime = pullResult.serverTime;
      if (changes.isNotEmpty) {
        final pushResponse = await _pushChangesWithServerTime(changes);
        if (pushResponse.error != null) {
          return pushResponse.error!;
        }
        serverTime = pushResponse.serverTime!;
      }

      final dropDirty = <String, int>{
        for (final entry in dirtySnapshot.entries)
          if (!localByKey.containsKey(entry.key)) entry.key: entry.value,
      };
      final dropDeletions = <String, int>{
        for (final entry in deletionsSnapshot.entries)
          entry.key: entry.value.deletedAt,
      };

      await _stateStore.markSyncCompleted(
        serverTime: serverTime,
        pushedUpserts: pushedUpserts,
        pushedDeletions: pushedDeletions,
        appliedRemoteTimestamps: const {},
        dropDirtyUpsertsUpTo: dropDirty,
        dropPendingDeletionsUpTo: dropDeletions,
      );

      return SyncResult(
        success: true,
        uploadedCount: changes.length,
      );
    } catch (e) {
      debugPrint('Error during Cloudflare force upload: $e');
      return SyncResult(
        success: false,
        errorMessage: 'Upload failed: $e',
      );
    }
  }

  Future<SyncResult> forceDownload() async {
    if (!isConfigured) {
      return const SyncResult(
        success: false,
        errorMessage: 'Cloudflare Worker URL and password are required.',
      );
    }

    try {
      await _stateStore.load();
      final dirtySnapshot = Map<String, int>.from(_stateStore.dirtyUpserts);
      final deletionsSnapshot =
          Map<String, PendingDeletion>.from(_stateStore.pendingDeletions);

      final pullResult = await _pullItems(since: null);
      if (pullResult.error != null) {
        return pullResult.error!;
      }

      final localItems = await _localDb.getAllWatchHistory();
      final localByKey = <String, WatchHistoryItem>{
        for (final item in localItems) WatchHistorySyncHooks.itemKey(item): item,
      };

      final toUpsert = <WatchHistoryItem>[];
      final appliedRemoteTimestamps = <String, int>{};
      final dropDirty = <String, int>{};
      final dropDeletions = <String, int>{};

      for (final remote in pullResult.items) {
        if (remote.deleted) {
          if (deletionsSnapshot.containsKey(remote.itemKey)) {
            dropDeletions[remote.itemKey] =
                deletionsSnapshot[remote.itemKey]!.deletedAt;
          }
          continue;
        }
        final item = remote.toWatchHistoryItem();
        final existing = localByKey[remote.itemKey];
        if (existing == null || _itemsDiffer(existing, item)) {
          toUpsert.add(item);
        }
        appliedRemoteTimestamps[remote.itemKey] = remote.updatedAt;
        if (dirtySnapshot.containsKey(remote.itemKey)) {
          dropDirty[remote.itemKey] = dirtySnapshot[remote.itemKey]!;
        }
        if (deletionsSnapshot.containsKey(remote.itemKey)) {
          dropDeletions[remote.itemKey] =
              deletionsSnapshot[remote.itemKey]!.deletedAt;
        }
      }

      if (toUpsert.isNotEmpty) {
        await _localDb.importWatchHistory(toUpsert, trackSync: false);
      }

      await _stateStore.markSyncCompleted(
        serverTime: pullResult.serverTime,
        pushedUpserts: const {},
        pushedDeletions: const {},
        appliedRemoteTimestamps: appliedRemoteTimestamps,
        dropDirtyUpsertsUpTo: dropDirty,
        dropPendingDeletionsUpTo: dropDeletions,
      );

      return SyncResult(
        success: true,
        downloadedCount: toUpsert.length,
      );
    } catch (e) {
      debugPrint('Error during Cloudflare force download: $e');
      return SyncResult(
        success: false,
        errorMessage: 'Download failed: $e',
      );
    }
  }

  Map<String, dynamic> _toActivePayload(WatchHistoryItem item, int updatedAt) {
    return {
      'tmdb_id': item.tmdbId,
      'title': item.title,
      'type': item.type,
      'poster_path': item.posterPath,
      'watched_at': item.watchedAt.millisecondsSinceEpoch,
      'season_number': item.seasonNumber,
      'episode_number': item.episodeNumber,
      'episode_title': item.episodeTitle,
      'user_rating': item.userRating,
      'notes': item.notes,
      'updated_at': updatedAt,
      'deleted': false,
    };
  }

  bool _itemsDiffer(WatchHistoryItem a, WatchHistoryItem b) {
    return a.title != b.title ||
        a.posterPath != b.posterPath ||
        a.watchedAt.millisecondsSinceEpoch != b.watchedAt.millisecondsSinceEpoch ||
        a.episodeTitle != b.episodeTitle ||
        a.userRating != b.userRating ||
        a.notes != b.notes;
  }

  Future<SyncResult?> _pushChanges(List<Map<String, dynamic>> changes) async {
    final res = await _pushChangesWithServerTime(changes);
    return res.error;
  }

  Future<({SyncResult? error, int? serverTime})> _pushChangesWithServerTime(
    List<Map<String, dynamic>> changes,
  ) async {
    int? latestServerTime;
    for (int i = 0; i < changes.length; i += _pushChunkSize) {
      final chunk = changes.skip(i).take(_pushChunkSize).toList();
      final response = await _client.post(
        _endpoint('/sync'),
        headers: _headers,
        body: json.encode({'changes': chunk}),
        timeout: _requestTimeout,
      );

      if (response.statusCode == 401) {
        return (
          error: const SyncResult(
            success: false,
            authFailed: true,
            errorMessage: 'Invalid worker password.',
          ),
          serverTime: null,
        );
      }

      if (response.statusCode != 200) {
        return (
          error: SyncResult(
            success: false,
            errorMessage: _extractErrorMessage(response.body, response.statusCode),
          ),
          serverTime: null,
        );
      }

      final decoded = _decodeJsonObject(response.body);
      if (decoded == null || decoded['ok'] != true) {
        return (
          error: const SyncResult(
            success: false,
            errorMessage: 'Unexpected response from Cloudflare Worker.',
          ),
          serverTime: null,
        );
      }
      latestServerTime = (decoded['server_time'] as num?)?.toInt();
    }
    return (error: null, serverTime: latestServerTime);
  }

  Future<({List<_RemoteWatchItem> items, int serverTime, SyncResult? error})>
      _pullItems({required int? since}) async {
    final items = <_RemoteWatchItem>[];
    int offset = 0;
    int? afterServerUpdatedAt;
    String? afterItemKey;
    int? firstServerTime;

    while (true) {
      final query = <String, String>{
        'limit': '$_pullPageSize',
        if (afterServerUpdatedAt != null && afterItemKey != null) ...{
          'after_server_updated_at': '$afterServerUpdatedAt',
          'after_item_key': afterItemKey,
        } else
          'offset': '$offset',
        if (since != null) 'since': '$since',
      };

      final response = await _client.get(
        _endpoint('/items', query),
        headers: _headers,
        timeout: _requestTimeout,
      );

      if (response.statusCode == 401) {
        return (
          items: const <_RemoteWatchItem>[],
          serverTime: 0,
          error: const SyncResult(
            success: false,
            authFailed: true,
            errorMessage: 'Invalid worker password.',
          ),
        );
      }

      if (response.statusCode != 200) {
        return (
          items: const <_RemoteWatchItem>[],
          serverTime: 0,
          error: SyncResult(
            success: false,
            errorMessage: _extractErrorMessage(response.body, response.statusCode),
          ),
        );
      }

      final decoded = _decodeJsonObject(response.body);
      if (decoded == null || decoded['ok'] != true) {
        return (
          items: const <_RemoteWatchItem>[],
          serverTime: 0,
          error: const SyncResult(
            success: false,
            errorMessage: 'Unexpected response from Cloudflare Worker.',
          ),
        );
      }
      firstServerTime ??= (decoded['server_time'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch;

      final rawList = decoded['items'] as List<dynamic>? ?? const [];
      for (final raw in rawList) {
        final parsed = _RemoteWatchItem.fromJson(raw);
        if (parsed != null) {
          items.add(parsed);
        }
      }

      final hasMore = decoded['has_more'] == true;
      if (!hasMore || rawList.isEmpty) {
        break;
      }

      final nextCursor = decoded['next_cursor'];
      if (nextCursor is Map &&
          nextCursor['server_updated_at'] is num &&
          nextCursor['item_key'] is String) {
        afterServerUpdatedAt =
            (nextCursor['server_updated_at'] as num).toInt();
        afterItemKey = nextCursor['item_key'] as String;
      } else {
        afterServerUpdatedAt = null;
        afterItemKey = null;
        offset += rawList.length;
      }
    }

    return (
      items: items,
      serverTime: firstServerTime,
      error: null,
    );
  }
}
