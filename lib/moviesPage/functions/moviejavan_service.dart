import 'dart:convert';
import 'dart:developer';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:Mirarr/moviesPage/functions/f2m_parser.dart' show sanitizeText;
import 'package:Mirarr/services/api_client.dart';

// Base64-encoded endpoint configuration (no CORS proxy; native platforms only).
const String _encodedBaseUrl =
    'aHR0cHM6Ly93aW5hcHBzZXJ2ZXIuY29tL3BsYXlzdG9yZS9hcGkv';
const String _encodedApiKey = 'MTY2MWU4YjYwMTI2ZDlmOQ==';
const String _apiVersion = '4.5.0';
const String _apiRegion = 'IR';

const Duration _searchCacheTtl = Duration(hours: 6);
const Duration _detailCacheTtl = Duration(minutes: 30);
const Duration _requestTimeout = Duration(seconds: 15);

final String _baseUrl = utf8.decode(base64Decode(_encodedBaseUrl));
final String _apiKey = utf8.decode(base64Decode(_encodedApiKey));

final RegExp _qualityRegex = RegExp(
  r'(2160|1440|1080|720|480|360)\s*p',
  caseSensitive: false,
);
final RegExp _labelNoiseRegex = RegExp(
  r'(دانلود|با\s*کیفیت|کیفیت|لینک|مستقیم|فیلم|سریال|قسمت|نسخه|کامل|\bdownload\b|\blink\b|moviejavan|مووی\s*جوان)',
  caseSensitive: false,
);
final RegExp _teaserLabelRegex = RegExp(
  r'تیزر|trailer',
  caseSensitive: false,
);
final RegExp _teaserUrlRegex = RegExp(
  r'/teaser/',
  caseSensitive: false,
);
final RegExp _decorNoiseRegex = RegExp(r'[*►⇩]+');
final RegExp _nonAlnumUnicodeRegex = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
final RegExp _punctRegex = RegExp(r'[()\[\]«»|/\\\-]+');
final RegExp _whitespaceRegex = RegExp(r'\s+');
final RegExp _nonNumericDotRegex = RegExp(r'[^\d.]+');
final RegExp _digitRegex = RegExp(r'\d+');

class _CacheEntry {
  final dynamic value;
  final DateTime expiresAt;

  const _CacheEntry({required this.value, required this.expiresAt});

  bool get isValid => DateTime.now().isBefore(expiresAt);
}

final Map<String, _CacheEntry> _responseCache = {};

/// Clears the in-memory MovieJavan response cache (used in tests and manual refresh).
@visibleForTesting
void clearMovieJavanCache() {
  _responseCache.clear();
}

/// A single direct download link for a movie from MovieJavan.
class MovieJavanMovieLink {
  final String quality;
  final String hint;
  final String url;
  final String size;

  const MovieJavanMovieLink({
    required this.quality,
    required this.hint,
    required this.url,
    required this.size,
  });

  /// Display title suitable for cards (includes resolution so badges detect it).
  String displayTitle(String movieTitle) {
    final parts = <String>[
      if (quality.isNotEmpty) quality,
      if (hint.isNotEmpty) hint,
    ];
    if (parts.isEmpty) {
      return movieTitle.isNotEmpty ? movieTitle : 'Direct Link';
    }
    if (movieTitle.isEmpty) return parts.join(' - ');
    return '$movieTitle (${parts.join(' - ')})';
  }
}

/// A single episode download link from MovieJavan.
class MovieJavanEpisode {
  final String name;
  final int order;
  final String url;
  final String size;

  const MovieJavanEpisode({
    required this.name,
    required this.order,
    required this.url,
    required this.size,
  });
}

/// A season grouping of MovieJavan episode download links.
class MovieJavanSeason {
  final String name;
  final int? seasonNumber;
  final List<MovieJavanEpisode> episodes;

  const MovieJavanSeason({
    required this.name,
    this.seasonNumber,
    required this.episodes,
  });
}

/// Builds a MovieJavan API URI for [endpoint] with optional extra query pairs.
Uri buildMovieJavanUri(String endpoint, {String? extra}) {
  final suffix = (extra != null && extra.isNotEmpty) ? '&&$extra' : '';
  return Uri.parse(
    '$_baseUrl$endpoint?api_secret_key=$_apiKey&&version=$_apiVersion&&sp=1&&country=$_apiRegion$suffix',
  );
}

String _normalizeDigits(String input) {
  const persian = '۰۱۲۳۴۵۶۷۸۹';
  const arabic = '٠١٢٣٤٥٦٧٨٩';
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final pIdx = persian.indexOf(ch);
    if (pIdx != -1) {
      buffer.write(pIdx);
      continue;
    }
    final aIdx = arabic.indexOf(ch);
    if (aIdx != -1) {
      buffer.write(aIdx);
      continue;
    }
    buffer.write(ch);
  }
  return buffer.toString();
}

String _normalizeTitle(String value) {
  return _normalizeDigits(value)
      .toLowerCase()
      .replaceAll(_nonAlnumUnicodeRegex, ' ')
      .replaceAll(_whitespaceRegex, ' ')
      .trim();
}

String _cleanLabel(dynamic value) {
  return (value?.toString() ?? '')
      .replaceAll(_decorNoiseRegex, '')
      .replaceAll(_whitespaceRegex, ' ')
      .trim();
}

String? _safeHttpUrl(dynamic raw) {
  final text = (raw?.toString() ?? '').trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  return uri.toString();
}

String _formatSizeMb(dynamic raw) {
  final cleaned = (raw?.toString() ?? '').replaceAll(_nonNumericDotRegex, '');
  final mb = double.tryParse(cleaned);
  if (mb == null || !mb.isFinite || mb <= 0) return '';
  if (mb >= 1024) {
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }
  return '${mb.round()} MB';
}

({String quality, String hint}) _describeLabel(String rawLabel) {
  final text = _cleanLabel(rawLabel);
  final match = _qualityRegex.firstMatch(text);
  final quality = match != null ? '${match.group(1)}p' : '';

  var remainder = text
      .replaceAll(_qualityRegex, ' ')
      .replaceAll(_labelNoiseRegex, ' ');
  // Translate remaining Persian descriptors (e.g. "دوبله فارسی", "زیرنویس چسبیده").
  remainder = sanitizeText(remainder);
  remainder = remainder
      .replaceAll(_labelNoiseRegex, ' ')
      .replaceAll(_punctRegex, ' ')
      .replaceAll(_whitespaceRegex, ' ')
      .trim();

  return (quality: quality, hint: remainder);
}

int? _parseOrdinalSeasonWord(String normalized) {
  const ordinals = <String, int>{
    'اول': 1,
    'دوم': 2,
    'سوم': 3,
    'چهارم': 4,
    'پنجم': 5,
    'ششم': 6,
    'هفتم': 7,
    'هشتم': 8,
    'نهم': 9,
    'دهم': 10,
  };
  for (final entry in ordinals.entries) {
    if (normalized.contains(entry.key)) return entry.value;
  }
  return null;
}

int? _extractSeasonNumber(String rawName, int fallbackIndex) {
  final normalized = _normalizeDigits(rawName);
  final match = _digitRegex.firstMatch(normalized);
  if (match != null) {
    return int.tryParse(match.group(0)!);
  }
  return _parseOrdinalSeasonWord(normalized) ?? (fallbackIndex + 1);
}

String _formatSeasonName(String rawName, int? seasonNumber) {
  final cleaned = _cleanLabel(rawName);
  if (cleaned.isEmpty) {
    return seasonNumber != null ? 'Season $seasonNumber' : 'Season';
  }
  final normalized = _normalizeDigits(cleaned);
  final sanitized = sanitizeText(normalized)
      .replaceAll(_whitespaceRegex, ' ')
      .trim();
  if (sanitized.isNotEmpty) {
    // Normalize bare "Season" + missing number.
    if (sanitized.toLowerCase() == 'season' && seasonNumber != null) {
      return 'Season $seasonNumber';
    }
    return sanitized;
  }
  return seasonNumber != null ? 'Season $seasonNumber' : 'Season';
}

String _formatEpisodeName(dynamic rawName, dynamic rawOrder, int index) {
  final order = int.tryParse(_normalizeDigits(rawOrder?.toString() ?? '')) ?? 0;
  final cleaned = _cleanLabel(rawName);
  if (cleaned.isNotEmpty) {
    final normalized = _normalizeDigits(cleaned);
    final sanitized = sanitizeText(normalized)
        .replaceAll(_whitespaceRegex, ' ')
        .trim();
    if (sanitized.isNotEmpty) {
      if (int.tryParse(sanitized) != null) {
        return 'Episode $sanitized';
      }
      if (sanitized.toLowerCase() == 'episode' && order > 0) {
        return 'Episode $order';
      }
      return sanitized;
    }
  }
  final num = order > 0 ? order : (index + 1);
  return 'Episode $num';
}

List<Map<String, dynamic>> _rankCandidates(
  List<Map<String, dynamic>> items,
  String targetTitle,
  String targetYear,
) {
  final wantTitle = _normalizeTitle(targetTitle);
  final wantYear = targetYear.length >= 4 ? targetYear.substring(0, 4) : '';

  int score(Map<String, dynamic> item) {
    final title = _normalizeTitle(item['title']?.toString() ?? '');
    final release = item['release']?.toString() ?? '';
    final year = release.length >= 4 ? release.substring(0, 4) : '';
    var points = 0;
    if (title.isNotEmpty && wantTitle.isNotEmpty) {
      if (title == wantTitle) {
        points += 10;
      } else if (title.contains(wantTitle)) {
        points += 4;
      }
    }
    if (wantYear.isNotEmpty && year == wantYear) {
      points += 5;
    }
    return points;
  }

  final sorted = List<Map<String, dynamic>>.from(items);
  sorted.sort((a, b) => score(b).compareTo(score(a)));
  return sorted;
}

Future<Map<String, dynamic>?> _fetchJson(
  Uri uri,
  Duration ttl, {
  ApiClient? client,
}) async {
  final useCache = client == null;
  final key = uri.toString();

  if (useCache) {
    final cached = _responseCache[key];
    if (cached != null && cached.isValid && cached.value is Map<String, dynamic>) {
      return cached.value as Map<String, dynamic>;
    }
  }

  final httpClient = client ?? apiClient;
  final response = await httpClient.get(uri, timeout: _requestTimeout);
  if (response.statusCode != 200) return null;

  final decoded = jsonDecode(response.body);
  if (decoded is! Map<String, dynamic>) return null;

  if (useCache) {
    _responseCache[key] = _CacheEntry(
      value: decoded,
      expiresAt: DateTime.now().add(ttl),
    );
  }
  return decoded;
}

/// Searches MovieJavan and returns the matching detail payload, or `null` if unavailable.
///
/// Runs directly from native clients without any CORS proxy. Returns `null` on web.
Future<Map<String, dynamic>?> findMovieJavanDetail({
  required String title,
  String imdbId = '',
  required String type,
  String year = '',
  String? alternateTitle,
  ApiClient? client,
}) async {
  if (kIsWeb) return null;

  final queries = <String>{
    if (title.trim().isNotEmpty) title.trim(),
    if (alternateTitle != null && alternateTitle.trim().isNotEmpty)
      alternateTitle.trim(),
  }.toList();
  if (queries.isEmpty) return null;

  final bucket = type == 'tvseries' ? 'tvseries' : 'movie';
  final seenIds = <String>{};
  final candidates = <Map<String, dynamic>>[];

  for (final q in queries) {
    try {
      final uri = buildMovieJavanUri(
        'search',
        extra: 'q=${Uri.encodeQueryComponent(q)}',
      );
      final data = await _fetchJson(uri, _searchCacheTtl, client: client);
      final list = data?[bucket];
      if (list is List) {
        for (final raw in list) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final id = item['videos_id']?.toString() ?? '';
          if (id.isNotEmpty && seenIds.add(id)) {
            candidates.add(item);
          }
        }
      }
    } catch (e) {
      log('MovieJavan search failed for "$q": $e');
    }
  }

  if (candidates.isEmpty) return null;

  final ranked = _rankCandidates(candidates, title, year).take(4);
  final wantImdb = imdbId.trim().toLowerCase();
  final wantTitles = queries.map(_normalizeTitle).where((t) => t.isNotEmpty).toSet();
  final wantYear = year.length >= 4 ? year.substring(0, 4) : '';

  for (final item in ranked) {
    final id = item['videos_id']?.toString() ?? '';
    if (id.isEmpty) continue;
    try {
      final uri = buildMovieJavanUri(
        'get_single_details',
        extra: 'type=$bucket&&id=${Uri.encodeQueryComponent(id)}',
      );
      final detail = await _fetchJson(uri, _detailCacheTtl, client: client);
      if (detail == null) continue;

      final gotImdb = (detail['imdbid']?.toString() ?? '').trim().toLowerCase();
      if (wantImdb.isNotEmpty && gotImdb.isNotEmpty && gotImdb == wantImdb) {
        return detail;
      }
      if (wantImdb.isEmpty || gotImdb.isEmpty) {
        final gotTitle = _normalizeTitle(detail['title']?.toString() ?? '');
        final release = detail['release']?.toString() ?? '';
        final gotYear = release.length >= 4 ? release.substring(0, 4) : '';
        if (wantTitles.contains(gotTitle) &&
            (wantYear.isEmpty || gotYear == wantYear)) {
          return detail;
        }
      }
    } catch (e) {
      log('MovieJavan detail failed for "$id": $e');
    }
  }

  return null;
}

/// Extracts movie download links from a MovieJavan `get_single_details` payload.
List<MovieJavanMovieLink> extractMovieJavanMovieLinks(
  Map<String, dynamic>? detail,
) {
  if (detail == null) return const [];

  final downloadLinks = detail['download_links'];
  final videos = detail['videos'];
  final raw = (downloadLinks is List && downloadLinks.isNotEmpty)
      ? downloadLinks
      : (videos is List ? videos : const []);

  final seenUrls = <String>{};
  final result = <MovieJavanMovieLink>[];

  for (final entry in raw) {
    if (entry is! Map) continue;
    final url = _safeHttpUrl(entry['download_url'] ?? entry['file_url']);
    if (url == null || !seenUrls.add(url)) continue;

    final label = _cleanLabel(entry['label']);
    if (_teaserLabelRegex.hasMatch(label) || _teaserUrlRegex.hasMatch(url)) {
      continue;
    }

    final described = _describeLabel(label);
    result.add(
      MovieJavanMovieLink(
        quality: described.quality,
        hint: described.hint,
        url: url,
        size: _formatSizeMb(entry['file_size']),
      ),
    );
  }

  return result;
}

/// Extracts season/episode download links from a MovieJavan `get_single_details` payload.
List<MovieJavanSeason> extractMovieJavanSeasons(Map<String, dynamic>? detail) {
  if (detail == null) return const [];
  final rawSeasons = detail['season'];
  if (rawSeasons is! List) return const [];

  final seasons = <MovieJavanSeason>[];
  for (var sIdx = 0; sIdx < rawSeasons.length; sIdx++) {
    final rawSeason = rawSeasons[sIdx];
    if (rawSeason is! Map) continue;

    final rawEpisodes = rawSeason['episodes'];
    if (rawEpisodes is! List) continue;

    final episodes = <MovieJavanEpisode>[];
    for (var eIdx = 0; eIdx < rawEpisodes.length; eIdx++) {
      final rawEp = rawEpisodes[eIdx];
      if (rawEp is! Map) continue;

      final url = _safeHttpUrl(rawEp['file_url'] ?? rawEp['download_url']);
      if (url == null) continue;

      final order =
          int.tryParse(_normalizeDigits(rawEp['order']?.toString() ?? '')) ?? 0;
      episodes.add(
        MovieJavanEpisode(
          name: _formatEpisodeName(rawEp['episodes_name'], rawEp['order'], eIdx),
          order: order,
          url: url,
          size: _formatSizeMb(rawEp['file_size']),
        ),
      );
    }

    if (episodes.isEmpty) continue;
    episodes.sort((a, b) => a.order.compareTo(b.order));

    final rawName = rawSeason['seasons_name']?.toString() ?? '';
    final seasonNumber = _extractSeasonNumber(rawName, sIdx);
    seasons.add(
      MovieJavanSeason(
        name: _formatSeasonName(rawName, seasonNumber),
        seasonNumber: seasonNumber,
        episodes: episodes,
      ),
    );
  }

  return seasons;
}

/// Finds the matching episode from [seasons] by [seasonNumber] and [episodeNumber].
MovieJavanEpisode? findMovieJavanEpisode(
  List<MovieJavanSeason> seasons,
  int seasonNumber,
  int episodeNumber,
) {
  for (final season in seasons) {
    if (season.seasonNumber != seasonNumber) continue;
    for (final ep in season.episodes) {
      if (ep.order == episodeNumber) return ep;
      final match = _digitRegex.firstMatch(_normalizeDigits(ep.name));
      if (match != null && int.tryParse(match.group(0)!) == episodeNumber) {
        return ep;
      }
    }
  }
  return null;
}

/// Convenience helper to fetch movie direct download links from MovieJavan.
Future<List<MovieJavanMovieLink>> fetchMovieJavanMovieDownloads({
  required String title,
  required String year,
  required String imdbId,
  String? alternateTitle,
  ApiClient? client,
}) async {
  try {
    final detail = await findMovieJavanDetail(
      title: title,
      imdbId: imdbId,
      type: 'movie',
      year: year,
      alternateTitle: alternateTitle,
      client: client,
    );
    return extractMovieJavanMovieLinks(detail);
  } catch (e) {
    log('MovieJavan movie fetch failed: $e');
    return const [];
  }
}

/// Convenience helper to fetch series seasons/episodes direct links from MovieJavan.
Future<List<MovieJavanSeason>> fetchMovieJavanSeriesDownloads({
  required String title,
  required String year,
  required String imdbId,
  String? alternateTitle,
  ApiClient? client,
}) async {
  try {
    final detail = await findMovieJavanDetail(
      title: title,
      imdbId: imdbId,
      type: 'tvseries',
      year: year,
      alternateTitle: alternateTitle,
      client: client,
    );
    return extractMovieJavanSeasons(detail);
  } catch (e) {
    log('MovieJavan series fetch failed: $e');
    return const [];
  }
}
