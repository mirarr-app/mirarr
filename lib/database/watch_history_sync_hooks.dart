import 'package:Mirarr/models/watch_history_model.dart';

/// Notifies the sync layer whenever local watch history rows are modified.
///
/// Kept separate from [WatchHistoryDatabase] so standalone database unit tests
/// run without initializing sync storage, while the app attaches a listener to
/// record dirty upserts/deletions and trigger debounced background sync.
class WatchHistorySyncHooks {
  WatchHistorySyncHooks._();

  static void Function(List<WatchHistoryItem> items)? onUpserted;
  static void Function(List<WatchHistoryItem> deletedItems)? onDeleted;

  static String itemKeyForParts(
    int tmdbId,
    String type,
    int? seasonNumber,
    int? episodeNumber,
  ) =>
      '${tmdbId}_${type}_${seasonNumber ?? 'null'}_${episodeNumber ?? 'null'}';

  static String itemKey(WatchHistoryItem item) => itemKeyForParts(
        item.tmdbId,
        item.type,
        item.seasonNumber,
        item.episodeNumber,
      );

  static void notifyUpserted(List<WatchHistoryItem> items) {
    if (items.isEmpty) return;
    onUpserted?.call(items);
  }

  static void notifyDeleted(List<WatchHistoryItem> deletedItems) {
    if (deletedItems.isEmpty) return;
    onDeleted?.call(deletedItems);
  }
}
