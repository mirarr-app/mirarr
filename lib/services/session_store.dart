import 'package:hive/hive.dart';

/// Immutable TMDB session credentials stored in Hive.
class TmdbSession {
  final String sessionId;
  final String accountId;

  const TmdbSession({
    required this.sessionId,
    required this.accountId,
  });
}

/// Safe accessor and mutator for the `sessionBox` Hive box.
///
/// Centralizes nullable reads and ensures logout clears every session key.
class SessionStore {
  static const String boxName = 'sessionBox';
  static const String sessionDataKey = 'sessionData';
  static const String accountIdKey = 'accountId';

  static Box? _defaultBox() {
    if (!Hive.isBoxOpen(boxName)) {
      return null;
    }
    return Hive.box(boxName);
  }

  static String? _readNonEmptyString(Box? box, String key) {
    final target = box ?? _defaultBox();
    if (target == null) return null;
    final raw = target.get(key);
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Returns the current TMDB session ID, or `null` if unavailable.
  static String? getSessionId([Box? box]) =>
      _readNonEmptyString(box, sessionDataKey);

  /// Returns the current TMDB account ID, or `null` if unavailable.
  static String? getAccountId([Box? box]) =>
      _readNonEmptyString(box, accountIdKey);

  /// Returns both `sessionId` and `accountId`, or `null` if either is missing.
  static TmdbSession? getSession([Box? box]) {
    final sessionId = getSessionId(box);
    final accountId = getAccountId(box);
    if (sessionId == null || accountId == null) return null;
    return TmdbSession(sessionId: sessionId, accountId: accountId);
  }

  /// Persists TMDB login credentials.
  static Future<void> saveSession({
    required String sessionId,
    required String accountId,
    Box? box,
  }) async {
    final target = box ?? _defaultBox();
    if (target == null) return;
    await target.put(sessionDataKey, sessionId);
    await target.put(accountIdKey, accountId);
  }

  /// Clears all persisted TMDB session credentials on logout.
  static Future<void> clearSession([Box? box]) async {
    final target = box ?? _defaultBox();
    if (target == null) return;
    await target.delete(sessionDataKey);
    await target.delete(accountIdKey);
  }
}
