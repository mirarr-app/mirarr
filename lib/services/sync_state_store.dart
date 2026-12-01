import 'dart:async';
import 'dart:convert';

import 'package:Mirarr/database/watch_history_sync_hooks.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

abstract class SyncKeyValueStorage {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<int?> getInt(String key);
  Future<void> setInt(String key, int value);
  Future<void> remove(String key);
}

class SharedPreferencesSyncStorage implements SyncKeyValueStorage {
  SharedPreferences? _prefs;

  Future<SharedPreferences> _instance() async =>
      _prefs ??= await SharedPreferences.getInstance();

  @override
  Future<String?> getString(String key) async => (await _instance()).getString(key);

  @override
  Future<void> setString(String key, String value) async =>
      (await _instance()).setString(key, value);

  @override
  Future<int?> getInt(String key) async => (await _instance()).getInt(key);

  @override
  Future<void> setInt(String key, int value) async =>
      (await _instance()).setInt(key, value);

  @override
  Future<void> remove(String key) async => (await _instance()).remove(key);
}

class InMemorySyncStorage implements SyncKeyValueStorage {
  final Map<String, Object> _data = {};

  @override
  Future<String?> getString(String key) async => _data[key] as String?;

  @override
  Future<void> setString(String key, String value) async => _data[key] = value;

  @override
  Future<int?> getInt(String key) async => _data[key] as int?;

  @override
  Future<void> setInt(String key, int value) async => _data[key] = value;

  @override
  Future<void> remove(String key) async => _data.remove(key);
}

class PendingDeletion {
  final String key;
  final int tmdbId;
  final String type;
  final int? seasonNumber;
  final int? episodeNumber;
  final int deletedAt;

  const PendingDeletion({
    required this.key,
    required this.tmdbId,
    required this.type,
    this.seasonNumber,
    this.episodeNumber,
    required this.deletedAt,
  });

  Map<String, dynamic> toJson() => {
        'key': key,
        'tmdb_id': tmdbId,
        'type': type,
        'season_number': seasonNumber,
        'episode_number': episodeNumber,
        'deleted_at': deletedAt,
      };

  static PendingDeletion? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final key = raw['key'];
    final tmdbId = raw['tmdb_id'];
    final type = raw['type'];
    final deletedAt = raw['deleted_at'];
    if (key is! String || tmdbId is! int || type is! String || deletedAt is! int) {
      return null;
    }
    return PendingDeletion(
      key: key,
      tmdbId: tmdbId,
      type: type,
      seasonNumber: raw['season_number'] as int?,
      episodeNumber: raw['episode_number'] as int?,
      deletedAt: deletedAt,
    );
  }
}

class SyncStateStore {
  static const String _lastServerSyncKey = 'cf_sync_last_server_time';
  static const String _lastSyncAtKey = 'cf_sync_last_sync_at';
  static const String _dirtyUpsertsKey = 'cf_sync_dirty_upserts';
  static const String _pendingDeletionsKey = 'cf_sync_pending_deletions';
  static const String _knownUpdatedAtKey = 'cf_sync_known_updated_at';

  final SyncKeyValueStorage _storage;
  Future<void> _queue = Future.value();
  bool _loaded = false;

  int? _lastServerSync;
  DateTime? _lastSyncAt;
  Map<String, int> _dirtyUpserts = {};
  Map<String, PendingDeletion> _pendingDeletions = {};
  Map<String, int> _knownUpdatedAt = {};
  int _lastGeneratedTs = 0;

  SyncStateStore([SyncKeyValueStorage? storage])
      : _storage = storage ?? SharedPreferencesSyncStorage();

  int? get lastServerSync => _lastServerSync;
  DateTime? get lastSyncAt => _lastSyncAt;
  Map<String, int> get dirtyUpserts => Map.unmodifiable(_dirtyUpserts);
  Map<String, PendingDeletion> get pendingDeletions =>
      Map.unmodifiable(_pendingDeletions);
  Map<String, int> get knownUpdatedAt => Map.unmodifiable(_knownUpdatedAt);

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await _loadInternal();
  }

  Future<void> load() => _serialize(_loadInternal);

  Future<void> _loadInternal() async {
    if (_loaded) return;
    _lastServerSync = await _storage.getInt(_lastServerSyncKey);
    final lastSyncAtMs = await _storage.getInt(_lastSyncAtKey);
    _lastSyncAt = lastSyncAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(lastSyncAtMs)
        : null;

    _dirtyUpserts = _decodeIntMap(await _storage.getString(_dirtyUpsertsKey));
    _knownUpdatedAt =
        _decodeIntMap(await _storage.getString(_knownUpdatedAtKey));
    _pendingDeletions =
        _decodePendingDeletions(await _storage.getString(_pendingDeletionsKey));
    _lastGeneratedTs = 0;
    for (final v in _dirtyUpserts.values) {
      if (v > _lastGeneratedTs) _lastGeneratedTs = v;
    }
    for (final v in _knownUpdatedAt.values) {
      if (v > _lastGeneratedTs) _lastGeneratedTs = v;
    }
    for (final d in _pendingDeletions.values) {
      if (d.deletedAt > _lastGeneratedTs) _lastGeneratedTs = d.deletedAt;
    }
    _loaded = true;
  }

  static Map<String, int> _decodeIntMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return {};
      final out = <String, int>{};
      for (final entry in decoded.entries) {
        if (entry.key is String && entry.value is int) {
          out[entry.key as String] = entry.value as int;
        }
      }
      return out;
    } catch (e) {
      debugPrint('Failed to decode sync int map: $e');
      return {};
    }
  }

  static Map<String, PendingDeletion> _decodePendingDeletions(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map) return {};
      final out = <String, PendingDeletion>{};
      for (final entry in decoded.entries) {
        final parsed = PendingDeletion.fromJson(entry.value);
        if (entry.key is String && parsed != null) {
          out[entry.key as String] = parsed;
        }
      }
      return out;
    } catch (e) {
      debugPrint('Failed to decode pending deletions: $e');
      return {};
    }
  }

  int _nextMonotonicTimestamp(List<WatchHistoryItem> items, int? overrideTs) {
    if (overrideTs != null) {
      if (overrideTs > _lastGeneratedTs) {
        _lastGeneratedTs = overrideTs;
      }
      return overrideTs;
    }
    var ts = DateTime.now().millisecondsSinceEpoch;
    for (final item in items) {
      final known = _knownUpdatedAt[WatchHistorySyncHooks.itemKey(item)] ?? 0;
      if (known >= ts) {
        ts = known + 1;
      }
    }
    if (_lastGeneratedTs >= ts) {
      ts = _lastGeneratedTs + 1;
    }
    _lastGeneratedTs = ts;
    return ts;
  }

  Future<void> recordUpserts(List<WatchHistoryItem> items, {int? timestampMs}) {
    if (items.isEmpty) return Future.value();
    return _serialize(() async {
      await ensureLoaded();
      final ts = _nextMonotonicTimestamp(items, timestampMs);
      for (final item in items) {
        final key = WatchHistorySyncHooks.itemKey(item);
        _pendingDeletions.remove(key);
        _dirtyUpserts[key] = ts;
        _knownUpdatedAt[key] = ts;
      }
      await _persistChanges();
    });
  }

  Future<void> recordDeletions(List<WatchHistoryItem> items, {int? timestampMs}) {
    if (items.isEmpty) return Future.value();
    return _serialize(() async {
      await ensureLoaded();
      final ts = _nextMonotonicTimestamp(items, timestampMs);
      for (final item in items) {
        final key = WatchHistorySyncHooks.itemKey(item);
        _dirtyUpserts.remove(key);
        _pendingDeletions[key] = PendingDeletion(
          key: key,
          tmdbId: item.tmdbId,
          type: item.type,
          seasonNumber: item.seasonNumber,
          episodeNumber: item.episodeNumber,
          deletedAt: ts,
        );
        _knownUpdatedAt[key] = ts;
      }
      await _persistChanges();
    });
  }

  Future<void> markSyncCompleted({
    required int serverTime,
    required Map<String, int> pushedUpserts,
    required Map<String, int> pushedDeletions,
    required Map<String, int> appliedRemoteTimestamps,
    Map<String, int> dropDirtyUpsertsUpTo = const {},
    Map<String, int> dropPendingDeletionsUpTo = const {},
    DateTime? syncedAt,
  }) {
    return _serialize(() async {
      await ensureLoaded();

      for (final entry in pushedUpserts.entries) {
        final current = _dirtyUpserts[entry.key];
        if (current != null && current <= entry.value) {
          _dirtyUpserts.remove(entry.key);
        }
        final known = _knownUpdatedAt[entry.key] ?? 0;
        if (entry.value > known) {
          _knownUpdatedAt[entry.key] = entry.value;
        }
        if (entry.value > _lastGeneratedTs) {
          _lastGeneratedTs = entry.value;
        }
      }

      for (final entry in pushedDeletions.entries) {
        final current = _pendingDeletions[entry.key];
        if (current != null && current.deletedAt <= entry.value) {
          _pendingDeletions.remove(entry.key);
        }
        final known = _knownUpdatedAt[entry.key] ?? 0;
        if (entry.value > known) {
          _knownUpdatedAt[entry.key] = entry.value;
        }
        if (entry.value > _lastGeneratedTs) {
          _lastGeneratedTs = entry.value;
        }
      }

      for (final entry in appliedRemoteTimestamps.entries) {
        final known = _knownUpdatedAt[entry.key] ?? 0;
        if (entry.value > known) {
          _knownUpdatedAt[entry.key] = entry.value;
        }
        if (entry.value > _lastGeneratedTs) {
          _lastGeneratedTs = entry.value;
        }
      }

      for (final entry in dropDirtyUpsertsUpTo.entries) {
        final current = _dirtyUpserts[entry.key];
        if (current != null && current <= entry.value) {
          _dirtyUpserts.remove(entry.key);
        }
      }

      for (final entry in dropPendingDeletionsUpTo.entries) {
        final current = _pendingDeletions[entry.key];
        if (current != null && current.deletedAt <= entry.value) {
          _pendingDeletions.remove(entry.key);
        }
      }

      _lastServerSync = serverTime;
      _lastSyncAt = syncedAt ?? DateTime.now();

      await Future.wait([
        _storage.setInt(_lastServerSyncKey, serverTime),
        _storage.setInt(_lastSyncAtKey, _lastSyncAt!.millisecondsSinceEpoch),
        _persistChanges(),
      ]);
    });
  }

  Future<void> clearAll() {
    return _serialize(() async {
      _lastServerSync = null;
      _lastSyncAt = null;
      _dirtyUpserts = {};
      _pendingDeletions = {};
      _knownUpdatedAt = {};
      _lastGeneratedTs = 0;
      _loaded = true;
      await Future.wait([
        _storage.remove(_lastServerSyncKey),
        _storage.remove(_lastSyncAtKey),
        _storage.remove(_dirtyUpsertsKey),
        _storage.remove(_pendingDeletionsKey),
        _storage.remove(_knownUpdatedAtKey),
      ]);
    });
  }

  Future<void> _persistChanges() async {
    await Future.wait([
      _storage.setString(_dirtyUpsertsKey, json.encode(_dirtyUpserts)),
      _storage.setString(
        _pendingDeletionsKey,
        json.encode({
          for (final entry in _pendingDeletions.entries)
            entry.key: entry.value.toJson(),
        }),
      ),
      _storage.setString(_knownUpdatedAtKey, json.encode(_knownUpdatedAt)),
    ]);
  }
}
