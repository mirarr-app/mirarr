import 'dart:async';

import 'package:Mirarr/database/watch_history_database.dart';
import 'package:Mirarr/database/watch_history_sync_hooks.dart';
import 'package:Mirarr/models/watch_history_model.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:Mirarr/services/cloudflare_sync_service.dart';
import 'package:Mirarr/services/sync_state_store.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CloudflareProvider extends ChangeNotifier {
  static const String _urlKey = 'cloudflare_worker_url';
  static const String _passwordKey = 'cloudflare_worker_password';
  static const String _autoSyncKey = 'cloudflare_auto_sync';
  static const String _lastSyncedUrlKey = 'cloudflare_synced_worker_url';
  static const Duration _autoSyncDebounce = Duration(milliseconds: 1200);

  String? _workerUrl;
  String? _password;
  String? _lastSyncedUrl;
  bool _autoSyncEnabled = true;
  bool _isConfigured = false;
  bool _isSyncing = false;
  bool _lastAuthFailed = false;
  String? _lastSyncError;
  DateTime? _lastSyncAt;
  int _syncGeneration = 0;

  SharedPreferences? _prefs;
  final SyncStateStore _stateStore;
  final WatchHistoryDatabase? _localDb;
  final ApiClient? _client;

  Timer? _debounceTimer;
  Future<SyncResult>? _activeSync;
  bool _resyncRequested = false;
  bool _disposed = false;

  CloudflareProvider({
    SyncStateStore? stateStore,
    WatchHistoryDatabase? localDb,
    ApiClient? client,
  })  : _stateStore = stateStore ?? SyncStateStore(),
        _localDb = localDb,
        _client = client {
    _attachDatabaseHooks();
  }

  String? get workerUrl => _workerUrl;
  String? get password => _password;
  bool get autoSyncEnabled => _autoSyncEnabled;
  bool get isConfigured => _isConfigured;
  bool get isSyncing => _isSyncing;
  bool get lastAuthFailed => _lastAuthFailed;
  String? get lastSyncError => _lastSyncError;
  DateTime? get lastSyncAt => _lastSyncAt;
  int get syncGeneration => _syncGeneration;

  void _attachDatabaseHooks() {
    WatchHistorySyncHooks.onUpserted = _handleLocalUpsert;
    WatchHistorySyncHooks.onDeleted = _handleLocalDelete;
  }

  void _handleLocalUpsert(List<WatchHistoryItem> items) {
    if (_disposed || !_isConfigured) return;
    _stateStore.recordUpserts(items).then((_) {
      if (!_disposed && _autoSyncEnabled) {
        _scheduleAutoSync();
      }
    });
  }

  void _handleLocalDelete(List<WatchHistoryItem> deletedItems) {
    if (_disposed || !_isConfigured) return;
    _stateStore.recordDeletions(deletedItems).then((_) {
      if (!_disposed && _autoSyncEnabled) {
        _scheduleAutoSync();
      }
    });
  }

  void _scheduleAutoSync() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_autoSyncDebounce, () {
      if (!_disposed && _isConfigured && _autoSyncEnabled) {
        syncInBackground();
      }
    });
  }

  bool _computeConfigured() {
    return _workerUrl != null &&
        CloudflareSyncService.isValidWorkerUrl(_workerUrl!) &&
        _password != null &&
        _password!.isNotEmpty &&
        !CloudflareSyncService.hasInvalidControlChars(_password!);
  }

  Future<void> loadConfig() async {
    _prefs ??= await SharedPreferences.getInstance();
    final storedUrl = _prefs?.getString(_urlKey);
    _workerUrl = storedUrl != null
        ? CloudflareSyncService.normalizeWorkerUrl(storedUrl)
        : null;
    _password = _prefs?.getString(_passwordKey);
    _lastSyncedUrl = _prefs?.getString(_lastSyncedUrlKey) ?? _workerUrl;
    _autoSyncEnabled = _prefs?.getBool(_autoSyncKey) ?? true;
    _isConfigured = _computeConfigured();

    await _stateStore.load();
    _lastSyncAt = _stateStore.lastSyncAt;
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> setConfig(String? url, String? password) async {
    _prefs ??= await SharedPreferences.getInstance();
    final normalizedUrl = (url != null && url.trim().isNotEmpty)
        ? CloudflareSyncService.normalizeWorkerUrl(url)
        : null;
    final cleanPassword =
        (password != null && password.isNotEmpty) ? password : null;

    final urlChanged = normalizedUrl == null ||
        (_lastSyncedUrl != null && _lastSyncedUrl != normalizedUrl) ||
        (_workerUrl != null && _workerUrl != normalizedUrl);

    _workerUrl = normalizedUrl;
    _password = cleanPassword;
    _isConfigured = _computeConfigured();
    _lastAuthFailed = false;
    _lastSyncError = null;

    if (urlChanged) {
      await _stateStore.clearAll();
      _lastSyncAt = null;
      _lastSyncedUrl = normalizedUrl;
    } else {
      _lastSyncedUrl ??= normalizedUrl;
    }

    await _saveConfig();
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _saveConfig() async {
    if (_workerUrl != null && _workerUrl!.isNotEmpty) {
      await _prefs?.setString(_urlKey, _workerUrl!);
    } else {
      await _prefs?.remove(_urlKey);
    }

    if (_password != null && _password!.isNotEmpty) {
      await _prefs?.setString(_passwordKey, _password!);
    } else {
      await _prefs?.remove(_passwordKey);
    }

    if (_lastSyncedUrl != null && _lastSyncedUrl!.isNotEmpty) {
      await _prefs?.setString(_lastSyncedUrlKey, _lastSyncedUrl!);
    } else {
      await _prefs?.remove(_lastSyncedUrlKey);
    }
  }

  Future<void> setAutoSync(bool enabled) async {
    _prefs ??= await SharedPreferences.getInstance();
    _autoSyncEnabled = enabled;
    await _prefs?.setBool(_autoSyncKey, enabled);
    if (!enabled) {
      _debounceTimer?.cancel();
    } else if (_isConfigured) {
      _scheduleAutoSync();
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> clearConfig() async {
    _prefs ??= await SharedPreferences.getInstance();
    _debounceTimer?.cancel();
    _workerUrl = null;
    _password = null;
    _lastSyncedUrl = null;
    _isConfigured = false;
    _lastAuthFailed = false;
    _lastSyncError = null;
    _lastSyncAt = null;
    await Future.wait([
      _prefs!.remove(_urlKey),
      _prefs!.remove(_passwordKey),
      _prefs!.remove(_lastSyncedUrlKey),
      _stateStore.clearAll(),
    ]);
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> onLocalDatabaseReplaced() async {
    await _stateStore.clearAll();
    _lastSyncAt = null;
    _syncGeneration++;
    if (!_disposed) {
      notifyListeners();
    }
  }

  CloudflareSyncService? get syncService {
    if (!_isConfigured) return null;
    return CloudflareSyncService(
      workerUrl: _workerUrl!,
      password: _password!,
      localDb: _localDb,
      client: _client,
      stateStore: _stateStore,
    );
  }

  Future<SyncStatusResult?> getSyncStatus() async {
    final service = syncService;
    if (service == null) return null;
    final status = await service.getSyncStatus();
    _lastAuthFailed = status.authFailed;
    if (status.errorMessage != null) {
      _lastSyncError = status.errorMessage;
    } else {
      _lastSyncError = null;
    }
    if (!_disposed) {
      notifyListeners();
    }
    return status;
  }

  void syncInBackground() {
    if (!_isConfigured || !_autoSyncEnabled) return;
    unawaited(syncNow());
  }

  Future<SyncResult> syncNow() {
    final service = syncService;
    if (service == null) {
      return Future.value(const SyncResult(
        success: false,
        errorMessage: 'Cloudflare Worker is not configured.',
      ));
    }

    if (_activeSync != null) {
      _resyncRequested = true;
      return _activeSync!;
    }

    return _enqueueSync((currentService) => currentService.sync());
  }

  Future<SyncResult> forceUpload() {
    return _enqueueSync((currentService) => currentService.forceUpload());
  }

  Future<SyncResult> forceDownload() {
    return _enqueueSync((currentService) => currentService.forceDownload());
  }

  Future<SyncResult> _enqueueSync(
    Future<SyncResult> Function(CloudflareSyncService service) action,
  ) {
    final service = syncService;
    if (service == null) {
      return Future.value(const SyncResult(
        success: false,
        errorMessage: 'Cloudflare Worker is not configured.',
      ));
    }

    final previous = _activeSync;
    late final Future<SyncResult> current;
    current = (previous == null
            ? Future<void>.value()
            : previous.then((_) {}, onError: (_) {}))
        .then((_) async {
      final currentService = syncService;
      if (_disposed || currentService == null) {
        return const SyncResult(
          success: false,
          errorMessage: 'Cloudflare Worker is not configured.',
        );
      }
      return _runSync(() => action(currentService));
    }).whenComplete(() {
      if (identical(_activeSync, current)) {
        _activeSync = null;
        if (_resyncRequested && !_disposed && _isConfigured && _autoSyncEnabled) {
          _resyncRequested = false;
          _scheduleAutoSync();
        } else {
          _resyncRequested = false;
        }
      }
    });

    _activeSync = current;
    return current;
  }

  Future<SyncResult> _runSync(Future<SyncResult> Function() action) async {
    _isSyncing = true;
    if (!_disposed) {
      notifyListeners();
    }

    try {
      final result = await action();
      _lastAuthFailed = result.authFailed;
      _lastSyncError = result.success ? null : result.errorMessage;
      if (result.success) {
        _lastSyncAt = _stateStore.lastSyncAt ?? DateTime.now();
        if (result.didModifyLocal) {
          _syncGeneration++;
        }
      }
      return result;
    } finally {
      _isSyncing = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    if (WatchHistorySyncHooks.onUpserted == _handleLocalUpsert) {
      WatchHistorySyncHooks.onUpserted = null;
    }
    if (WatchHistorySyncHooks.onDeleted == _handleLocalDelete) {
      WatchHistorySyncHooks.onDeleted = null;
    }
    super.dispose();
  }
}
