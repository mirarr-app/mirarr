import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:Mirarr/services/anubis_solver.dart';
import 'package:Mirarr/services/api_client.dart';

class F2MLink {
  final String label;
  final String url;

  const F2MLink({required this.label, required this.url});
}

class F2MDownloadItem {
  final String title;
  final String quality;
  final String encoder;
  final String size;
  final List<String> extraTags;
  final List<F2MLink> links;

  const F2MDownloadItem({
    required this.title,
    required this.quality,
    required this.encoder,
    required this.size,
    required this.extraTags,
    required this.links,
  });
}

class F2MSeasonGroup {
  final String seasonName;
  final List<F2MDownloadItem> items;

  const F2MSeasonGroup({required this.seasonName, required this.items});
}

String sanitizeText(String input) {
  if (input.isEmpty) return input;
  String text = input;

  // Dictionary translations
  text = text.replaceAll('بدون حذفیات', 'Uncut');
  text = text.replaceAll('دو زبانه', 'Dual Audio');
  text = text.replaceAll('دوبله فارسی', 'Persian Dubbed');
  text = text.replaceAll('دوبله', 'Dubbed');
  text = text.replaceAll('زیرنویس چسبیده', 'Soft Subbed');
  text = text.replaceAll('زیرنویس فارسی', 'Persian Subs');
  text = text.replaceAll('زیرنویس', 'Subs');
  text = text.replaceAll('کیفیت', 'Quality');
  text = text.replaceAll('انکودر', 'Encoder');
  text = text.replaceAll('میانگین حجم', 'Avg Size');
  text = text.replaceAll('حجم', 'Size');
  text = text.replaceAll('نامشخص', '');
  text = text.replaceAll('فصل', 'Season');
  text = text.replaceAll('قسمت', 'Episode');
  text = text.replaceAll('دانلود', 'Download');
  text = text.replaceAll('لینک', 'Link');
  text = text.replaceAll('فیلم', '');

  // Strip any remaining Persian / Arabic characters
  text = text.replaceAll(
    RegExp(
      r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]+',
    ),
    '',
  );

  // Clean up punctuation and whitespace
  text = text.replaceAll(RegExp(r'^[^\w\d\(\)\[\]\-]+'), '');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text;
}

List<F2MSeasonGroup> parseF2MDownloads(String html) {
  try {
    final document = html_parser.parse(html);
    final sec = document.getElementById('downloads');
    if (sec == null) return [];

    final legacy = _parseLegacyDownloads(sec);
    if (legacy.isNotEmpty) return legacy;

    return _parseFdlDownloads(sec);
  } catch (e) {
    return [];
  }
}

List<F2MSeasonGroup> _parseLegacyDownloads(Element sec) {
  final List<F2MSeasonGroup> result = [];
  final seasons = sec.querySelectorAll('.download-season');

  if (seasons.isNotEmpty) {
    for (final season in seasons) {
      final sName = _seasonName(season);
      final lists = season
          .querySelectorAll('.download-list')
          .where((dl) => _findParent(dl, 'download-season') == season);
      final items = _parseLists(lists);
      if (items.isNotEmpty) {
        result.add(F2MSeasonGroup(seasonName: sName, items: items));
      }
    }
  } else {
    final lists = sec
        .querySelectorAll('.download-list')
        .where((dl) => _findParent(dl, 'download-season') == null);
    final items = _parseLists(lists);
    if (items.isNotEmpty) {
      result.add(F2MSeasonGroup(seasonName: '', items: items));
    }
  }

  return result;
}

List<F2MSeasonGroup> _parseFdlDownloads(Element sec) {
  final fdl = sec.querySelector('.fdl');
  if (fdl == null) return [];

  final jsonGroups = _parseFdlSeriesJson(sec, fdl);
  if (jsonGroups.isNotEmpty) return jsonGroups;

  return _parseFdlMovieHtml(fdl);
}

List<String> _fdlTypeTags({String? type, String text = ''}) {
  final raw = text.trim();
  final normalizedType = (type ?? '').trim().toLowerCase();
  final tags = <String>[];

  void add(String tag) {
    if (tag.isNotEmpty && !tags.contains(tag)) tags.add(tag);
  }

  if (raw.contains('بدون حذفیات')) add('Uncut');
  if (raw.contains('دو زبانه')) add('Dual Audio');

  if (raw.contains('دوبله فارسی') ||
      normalizedType == 'dub' ||
      normalizedType == 'dubbed') {
    add('Persian Dubbed');
  } else if (raw.contains('دوبله') || normalizedType.contains('dub')) {
    add('Dubbed');
  }

  if (raw.contains('زیرنویس چسبیده') ||
      normalizedType == 'sub' ||
      normalizedType == 'softsub') {
    add('Soft Subbed');
  } else if (raw.contains('زیرنویس فارسی')) {
    add('Persian Subs');
  } else if (raw.contains('زیرنویس') || normalizedType.contains('sub')) {
    add('Subs');
  }

  if (raw.contains('صوت')) add('Audio');

  if (tags.isEmpty) {
    final clean = sanitizeText(raw);
    if (clean.isNotEmpty) add(clean);
  }
  return tags;
}

String _normalizeFdlSize(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return '';

  const persianDigits = '۰۱۲۳۴۵۶۷۸۹';
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < 10; i++) {
    text = text.replaceAll(persianDigits[i], '$i');
    text = text.replaceAll(arabicDigits[i], '$i');
  }
  text = text
      .replaceAll('٫', '.')
      .replaceAll('٬', '')
      .replaceAll('گیگابایت', 'GB')
      .replaceAll('مگابایت', 'MB')
      .replaceAll('کیلوبایت', 'KB')
      .replaceAll('بایت', 'B')
      .replaceAll('گیگ', 'GB')
      .replaceAll('مگ', 'MB');
  return sanitizeText(text);
}

String _formatSizeMb(num? value) {
  if (value == null || value <= 0) return '';
  if (value >= 1024) {
    final gb = value / 1024;
    var text = gb.toStringAsFixed(1);
    if (text.endsWith('.0')) text = text.substring(0, text.length - 2);
    return '$text GB';
  }
  return '${value.round()} MB';
}

String _joinDownloadUrl(String base, String path) {
  final normalizedBase = base.endsWith('/') ? base : '$base/';
  final normalizedPath = path.startsWith('/') ? path.substring(1) : path;
  return '$normalizedBase$normalizedPath';
}

Map<String, String> _fdlTabLabels(Element fdl) {
  final labels = <String, String>{};
  for (final tab in fdl.querySelectorAll('.fdl-tab')) {
    final type = tab.attributes['data-type']?.trim().toLowerCase();
    if (type == null || type.isEmpty) continue;
    labels[type] = _textOf(tab);
  }
  return labels;
}

Element? _fdlMainDownloadLink(Element row) {
  final main = row.querySelector('a.fdl-main[href]');
  if (main != null) {
    final href = (main.attributes['href'] ?? '').trim();
    if (href.startsWith('http')) return main;
  }
  for (final a in row.querySelectorAll('a.fdl-btn[href], a[download][href]')) {
    final href = (a.attributes['href'] ?? '').trim();
    if (!href.startsWith('http')) continue;
    if (href.contains('playit=')) continue;
    return a;
  }
  return null;
}

List<F2MSeasonGroup> _parseFdlMovieHtml(Element fdl) {
  final items = <F2MDownloadItem>[];
  final topInfo = _fdlTypeTags(
    text: _textOf(fdl.querySelector('.fdl-top .fdl-info')),
  );

  final tagsByListId = <String, List<String>>{};
  final tagsByType = <String, List<String>>{};
  for (final tab in fdl.querySelectorAll('.fdl-tab')) {
    final type = tab.attributes['data-type']?.trim().toLowerCase();
    final tags = _fdlTypeTags(type: type, text: _textOf(tab));
    if (type != null && type.isNotEmpty) tagsByType[type] = tags;
    final controls = tab.attributes['aria-controls']?.trim();
    if (controls != null && controls.isNotEmpty) {
      tagsByListId[controls] = tags;
    }
  }

  for (final list in fdl.querySelectorAll('.fdl-list')) {
    final listId = list.attributes['id']?.trim() ?? '';
    var typeTags = tagsByListId[listId];
    if (typeTags == null) {
      final suffix = listId.split('-').last.toLowerCase();
      typeTags = tagsByType[suffix] ?? _fdlTypeTags(type: suffix);
    }
    final combinedTags = <String>{...topInfo, ...typeTags}.toList();

    for (final section in list.querySelectorAll('.fdl-q')) {
      final rawQuality = _textOf(section.querySelector('.fdl-qname'));
      final cleanQuality = sanitizeText(rawQuality);

      for (final row in section.querySelectorAll('.fdl-row')) {
        final link = _fdlMainDownloadLink(row);
        if (link == null) continue;
        final href = (link.attributes['href'] ?? '').trim();
        final label = _textOf(link);

        final rawSpec = _textOf(row.querySelector('.fdl-spec'));
        final cleanSpec = sanitizeText(rawSpec);
        final rawSub = _textOf(row.querySelector('.fdl-sub'));
        final rawSize = _textOf(row.querySelector('.fdl-size'));
        final cleanSize = _normalizeFdlSize(rawSize);

        String mainTitle = cleanQuality;
        if (mainTitle.isEmpty) {
          if (rawQuality.contains('صدا') || rawQuality.contains('صوت')) {
            mainTitle = 'Audio Only';
          } else {
            mainTitle = cleanSpec;
          }
        }
        if (mainTitle.isEmpty) mainTitle = 'Download';

        final rowTags = <String>{
          ...combinedTags,
          ..._fdlTypeTags(text: rawSub),
        }.toList();

        items.add(
          F2MDownloadItem(
            title: mainTitle,
            quality: cleanQuality,
            encoder: cleanSpec,
            size: cleanSize,
            extraTags: rowTags,
            links: [
              F2MLink(
                label: sanitizeText(label).isEmpty
                    ? 'Download'
                    : sanitizeText(label),
                url: href,
              ),
            ],
          ),
        );
      }
    }
  }

  if (items.isEmpty) return [];
  return [F2MSeasonGroup(seasonName: '', items: items)];
}

num? _fdlAsNum(dynamic value) {
  if (value is num) return value;
  if (value == null) return null;
  return num.tryParse(value.toString());
}

String _fdlSeasonBadge(dynamic note) {
  if (note is Map) {
    for (final value in note.values) {
      final values = value is List ? value : [value];
      for (final entry in values) {
        final text = entry?.toString() ?? '';
        if (text.contains('به اتمام رسیده')) return 'Completed';
        if (text.contains('در حال پخش')) return 'Ongoing';
      }
    }
  }
  return '';
}

List<F2MSeasonGroup> _parseFdlSeriesJson(Element sec, Element fdl) {
  Map<dynamic, dynamic>? data;
  for (final script in sec.querySelectorAll('script')) {
    final type = (script.attributes['type'] ?? '').trim().toLowerCase();
    if (type != 'application/json') continue;
    final raw = script.text.trim();
    if (raw.isEmpty) continue;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['seasons'] is List) {
        data = decoded;
        break;
      }
    } catch (_) {
      // Ignore non-download JSON blocks.
    }
  }
  if (data == null) return [];

  final tabLabels = _fdlTabLabels(fdl);
  final baseMap = data['base'] is Map ? data['base'] as Map : const {};

  final seasonLabels = <int, String>{};
  for (final button in sec.querySelectorAll('.fdl-season')) {
    final index = int.tryParse(button.attributes['data-season'] ?? '');
    if (index == null) continue;
    seasonLabels[index] = _textOf(button);
  }

  final groups = <F2MSeasonGroup>[];
  final seasons = data['seasons'] as List;
  for (var seasonIndex = 0; seasonIndex < seasons.length; seasonIndex++) {
    final season = seasons[seasonIndex];
    if (season is! Map) continue;
    final items = <F2MDownloadItem>[];

    final types = season['types'];
    if (types is Map) {
      for (final typeEntry in types.entries) {
        final typeKey = typeEntry.key.toString();
        final normalizedType = typeKey.toLowerCase();
        final typeTags = _fdlTypeTags(
          type: typeKey,
          text: tabLabels[normalizedType] ?? '',
        );
        final qualities = typeEntry.value;
        if (qualities is! List) continue;

        for (final qualityEntry in qualities) {
          if (qualityEntry is! Map) continue;
          final rawQuality = qualityEntry['q']?.toString() ?? '';
          final rawSpec = qualityEntry['spec']?.toString() ?? '';
          final eps = qualityEntry['eps'];
          if (eps is! List) continue;

          final links = <F2MLink>[];
          final seenUrls = <String>{};
          String? singleSize;
          for (final ep in eps) {
            if (ep is! List || ep.length < 7) continue;
            final number = ep[0]?.toString() ?? '${links.length + 1}';
            final baseIndex = ep[5]?.toString() ?? '';
            final path = ep[6]?.toString() ?? '';
            if (path.isEmpty) continue;
            final base =
                baseMap[baseIndex]?.toString() ??
                (baseMap.length == 1 ? baseMap.values.first?.toString() : null);
            if (base == null || base.isEmpty) continue;
            final url = _joinDownloadUrl(base, path);
            if (!seenUrls.add(url)) continue;

            final size = _formatSizeMb(_fdlAsNum(ep[3]));
            if (size.isNotEmpty) singleSize ??= size;
            links.add(
              F2MLink(
                label: size.isEmpty ? 'E$number' : 'E$number · $size',
                url: url,
              ),
            );
          }
          if (links.isEmpty) continue;

          final cleanQuality = sanitizeText(rawQuality);
          final cleanSpec = sanitizeText(rawSpec);
          var title = cleanQuality;
          if (title.isEmpty) title = cleanSpec;
          if (title.isEmpty) title = 'Download';

          items.add(
            F2MDownloadItem(
              title: title,
              quality: cleanQuality,
              encoder: cleanSpec,
              size: links.length == 1 ? (singleSize ?? '') : '',
              extraTags: typeTags,
              links: links,
            ),
          );
        }
      }
    }

    if (items.isEmpty) continue;

    final rawLabel = seasonLabels[seasonIndex] ?? '';
    var seasonName = rawLabel.isEmpty
        ? 'Season ${seasonIndex + 1}'
        : _translateSeasonName(rawLabel);
    if (seasonName.isEmpty) seasonName = 'Season ${seasonIndex + 1}';
    final badge = _fdlSeasonBadge(season['note']);
    if (badge.isNotEmpty) seasonName = '$seasonName [$badge]';

    groups.add(F2MSeasonGroup(seasonName: seasonName, items: items));
  }

  return groups;
}

List<F2MDownloadItem> _parseLists(Iterable<Element> lists) {
  final List<F2MDownloadItem> result = [];
  for (final dl in lists) {
    final titleEl =
        dl.querySelector('p.title span') ?? dl.querySelector('p.title');
    final rawTitle = _textOf(titleEl);

    // Extract extra tags from rawTitle
    final extraTags = <String>[];
    if (rawTitle.contains('بدون حذفیات')) {
      extraTags.add('Uncut');
    }
    if (rawTitle.contains('دو زبانه')) {
      extraTags.add('Dual Audio');
    }
    if (rawTitle.contains('دوبله فارسی')) {
      extraTags.add('Persian Dubbed');
    } else if (rawTitle.contains('دوبله')) {
      extraTags.add('Dubbed');
    }
    if (rawTitle.contains('زیرنویس چسبیده')) {
      extraTags.add('Soft Subbed');
    } else if (rawTitle.contains('زیرنویس فارسی')) {
      extraTags.add('Persian Subs');
    } else if (rawTitle.contains('زیرنویس')) {
      extraTags.add('Subs');
    }

    for (final li in _directChildren(
      dl,
      'ul',
    ).expand((ul) => _directChildren(ul, 'li'))) {
      final rawQuality = _field(li, 'کیفیت');
      final rawEncoder = _field(li, 'انکودر');
      final sizeAvg = _field(li, 'میانگین حجم');
      final rawSize = sizeAvg.isNotEmpty ? sizeAvg : _field(li, 'حجم');

      final cleanQuality = sanitizeText(rawQuality);
      final cleanEncoder = sanitizeText(rawEncoder);
      final cleanSize = sanitizeText(rawSize);

      // Quality is the main title!
      String mainTitle = cleanQuality;
      if (mainTitle.isEmpty) {
        final cleanRawTitle = sanitizeText(rawTitle);
        mainTitle = cleanRawTitle;
      }
      if (mainTitle.isEmpty) {
        mainTitle = 'HD Quality';
      }

      final links = _episodeLinks(li);
      if (links.isNotEmpty) {
        result.add(
          F2MDownloadItem(
            title: mainTitle,
            quality: cleanQuality,
            encoder: cleanEncoder,
            size: const {'—', '-', '–', 'mdash;'}.contains(cleanSize)
                ? ''
                : cleanSize,
            extraTags: extraTags,
            links: links
                .map(
                  (l) => F2MLink(
                    label: sanitizeText(l.$1).isEmpty
                        ? 'Download'
                        : sanitizeText(l.$1),
                    url: l.$2,
                  ),
                )
                .toList(),
          ),
        );
      }
    }
  }
  return result;
}

String _seasonName(Element season) {
  final btn = season.querySelector('button');
  if (btn == null) return 'Season';

  final badge = btn.querySelector('span');
  final badgeText = _textOf(badge);

  String rawName = btn.nodes
      .whereType<Text>()
      .map((t) => t.text.trim())
      .where((t) => t.isNotEmpty)
      .join(' ')
      .trim();

  if (rawName.isEmpty) {
    rawName = _textOf(btn);
  }

  if (badgeText.isNotEmpty && rawName.contains(badgeText)) {
    rawName = rawName.replaceAll(badgeText, '').trim();
  }

  final cleanName = _translateSeasonName(rawName);
  final cleanBadge = _translateBadge(badgeText);

  if (cleanBadge.isNotEmpty) {
    return '$cleanName [$cleanBadge]';
  }
  return cleanName;
}

String _translateSeasonName(String input) {
  if (input.isEmpty) return 'Season';
  String text = input;

  const persianDigits = ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹'];
  const englishDigits = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
  for (int i = 0; i < 10; i++) {
    text = text.replaceAll(persianDigits[i], englishDigits[i]);
  }

  final Map<String, String> seasonMap = {
    'اول': '1',
    'دوم': '2',
    'سوم': '3',
    'چهارم': '4',
    'پنجم': '5',
    'ششم': '6',
    'هفتم': '7',
    'هشتم': '8',
    'نهم': '9',
    'دهم': '10',
    'یازدهم': '11',
    'دوازدهم': '12',
    'سیزدهم': '13',
    'چهاردهم': '14',
    'پانزدهم': '15',
    'شانزدهم': '16',
    'هفدهم': '17',
    'هجدهم': '18',
    'نوزدهم': '19',
    'بیستم': '20',
  };

  for (final entry in seasonMap.entries) {
    if (text.contains(entry.key)) {
      return 'Season ${entry.value}';
    }
  }

  final numMatch = RegExp(r'\d+').firstMatch(text);
  if (numMatch != null) {
    final sNum = int.tryParse(numMatch.group(0) ?? '') ?? 1;
    return 'Season $sNum';
  }

  final clean = sanitizeText(text);
  if (clean.isEmpty) return 'Season';
  if (!clean.toLowerCase().contains('season')) {
    return 'Season $clean';
  }
  return clean;
}

String _translateBadge(String input) {
  if (input.isEmpty) return '';
  if (input.contains('به اتمام رسیده')) return 'Completed';
  if (input.contains('در حال پخش')) return 'Ongoing';
  return sanitizeText(input);
}

String _field(Element row, String labelKey) {
  final key = labelKey.replaceAll(' ', '');
  for (final span in row.querySelectorAll('span')) {
    final label = _textOf(span).replaceAll(RegExp(r'\s+'), '');
    final raw = _textOf(span);
    if (!label.contains(key) || !raw.contains(':')) continue;

    final nxt = span.nextElementSibling;
    if (nxt != null) {
      final val = _textOf(nxt);
      if (val.isNotEmpty) return val;
    }

    final parentNode = span.parentNode;
    if (parentNode != null) {
      final siblings = parentNode.nodes;
      final i = siblings.indexOf(span);
      if (i >= 0 && i + 1 < siblings.length) {
        final next = siblings[i + 1];
        if (next is Text) {
          final val = next.text.trim();
          if (val.isNotEmpty) return val;
        }
      }
    }

    final parentText = _textOf(span.parent);
    final idx = parentText.indexOf(':');
    if (idx >= 0 && idx + 1 < parentText.length) {
      return parentText.substring(idx + 1).trim();
    }
  }
  return '';
}

List<(String, String)> _episodeLinks(Element container) {
  final links = <(String, String)>[];
  final seen = <String>{};

  for (final a in container.querySelectorAll('a.btn-default[href]')) {
    final href = (a.attributes['href'] ?? '').trim();
    if (!href.startsWith('http') || !seen.add(href)) continue;
    final label = _textOf(a).isEmpty ? 'Download' : _textOf(a);
    links.add((label, href));
  }
  if (links.isNotEmpty) return links;

  for (final a in container.querySelectorAll('a[onclick]')) {
    final onclick = a.attributes['onclick'] ?? '';
    if (!onclick.contains('handleDownloadClick')) continue;
    final href = _extractHandleDownloadClickUrl(onclick);
    if (href == null || !seen.add(href)) continue;
    final label = _textOf(a).isEmpty ? 'Download' : _textOf(a);
    links.add((label, href));
  }
  return links;
}

String? _extractHandleDownloadClickUrl(String onclick) {
  final single = onclick.indexOf("'");
  if (single >= 0) {
    final end = onclick.indexOf("'", single + 1);
    if (end > single) return onclick.substring(single + 1, end);
  }
  final dbl = onclick.indexOf('"');
  if (dbl >= 0) {
    final end = onclick.indexOf('"', dbl + 1);
    if (end > dbl) return onclick.substring(dbl + 1, end);
  }
  return null;
}

Element? _findParent(Element el, String className) {
  Element? p = el.parent;
  while (p != null) {
    if (p.classes.contains(className)) return p;
    p = p.parent;
  }
  return null;
}

Iterable<Element> _directChildren(Element parent, String tag) {
  return parent.children.where((c) => c.localName == tag);
}

String _textOf(Element? el) {
  if (el == null) return '';
  return el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Default F2M origin tried before consulting [defaultF2MSourcesUrl].
const String defaultF2MOrigin = 'https://www.nilfgaard.top';

/// Remote list of newline-separated fallback F2M base URLs.
const String defaultF2MSourcesUrl =
    'https://raw.githubusercontent.com/mirarr-app/sources/refs/heads/main/f2msources.txt';

/// Web-only CORS proxy worker origins keyed by region.
const String f2mWebProxyIranOrigin = 'https://f2m.parsaoo.ir';
const String f2mWebProxyWorldwideOrigin = 'https://f2m.maybeparsa.top';

/// Returns the web CORS proxy origin for [region].
String getF2MWebProxyOrigin(String region) {
  return region == 'iran' ? f2mWebProxyIranOrigin : f2mWebProxyWorldwideOrigin;
}

Uri _buildF2MRequestUri(
  Uri target, {
  required bool useWebProxy,
  required String region,
}) {
  if (!useWebProxy) return target;
  final proxyOrigin = getF2MWebProxyOrigin(region);
  return Uri.parse(
    '$proxyOrigin/?url=${Uri.encodeQueryComponent(target.toString())}',
  );
}

String _normalizeOrigin(String raw) =>
    raw.trim().replaceAll(RegExp(r'/+$'), '');

/// Parses newline-separated F2M base URLs from [rawText], deduplicating and
/// optionally excluding [excludeOrigin].
List<String> parseF2MSourcesList(String rawText, {String? excludeOrigin}) {
  final excluded = excludeOrigin != null
      ? _normalizeOrigin(excludeOrigin).toLowerCase()
      : null;
  final seen = <String>{};
  final origins = <String>[];

  for (final line in rawText.split(RegExp(r'\r?\n'))) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        !(parsed.scheme == 'http' || parsed.scheme == 'https') ||
        parsed.host.isEmpty) {
      continue;
    }
    final normalized = _normalizeOrigin(trimmed);
    final key = normalized.toLowerCase();
    if (key == excluded || !seen.add(key)) continue;
    origins.add(normalized);
  }
  return origins;
}

String _resolveF2MPageUrl(String path, String origin, String defaultOrigin) {
  if (!path.startsWith('http')) {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return '$origin$normalizedPath';
  }
  final parsedPath = Uri.tryParse(path);
  final parsedDefault = Uri.tryParse(defaultOrigin);
  if (parsedPath != null &&
      parsedDefault != null &&
      origin != defaultOrigin &&
      parsedPath.host == parsedDefault.host) {
    final query = parsedPath.hasQuery ? '?${parsedPath.query}' : '';
    return '$origin${parsedPath.path}$query';
  }
  return path;
}

/// Sends an F2M request directly (solving Anubis challenges on native) or
/// through the web CORS proxy worker when [useWebProxy] is true.
Future<http.Response> _sendF2MRequest({
  required ApiClient client,
  required bool useWebProxy,
  required String method,
  required Uri uri,
  Map<String, String>? headers,
  Object? body,
  required Duration timeout,
}) {
  if (useWebProxy) {
    if (method == 'POST') {
      return client.post(uri, headers: headers, body: body, timeout: timeout);
    }
    return client.get(uri, headers: headers, timeout: timeout);
  }
  return sendAnubisProtectedRequest(
    client,
    method,
    uri,
    headers: headers,
    body: body,
    timeout: timeout,
  );
}

/// Attempts to search and parse F2M downloads from a single [origin].
///
/// Returns `null` if the origin failed (network/timeout, non-2xx status,
/// invalid JSON, or detail page failure) so callers can try fallback origins.
Future<List<F2MSeasonGroup>?> _tryFetchF2MFromOrigin({
  required String origin,
  required String formattedId,
  required String defaultOrigin,
  required ApiClient client,
  required bool useWebProxy,
  required String region,
}) async {
  final normalizedOrigin = _normalizeOrigin(origin);
  try {
    final searchUri = _buildF2MRequestUri(
      Uri.parse('$normalizedOrigin/quick-search'),
      useWebProxy: useWebProxy,
      region: region,
    );
    final response = await _sendF2MRequest(
      client: client,
      useWebProxy: useWebProxy,
      method: 'POST',
      uri: searchUri,
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body:
          'q=${Uri.encodeQueryComponent(formattedId)}&sort=${Uri.encodeQueryComponent('modified_at:desc')}',
      timeout: const Duration(seconds: 10),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) return null;

    String? pageUrl;
    for (final item in decoded) {
      if (item is! Map) continue;
      if (item['imdb_id']?.toString() != formattedId) continue;
      final path = item['url']?.toString();
      if (path == null || path.isEmpty) continue;
      pageUrl = _resolveF2MPageUrl(path, normalizedOrigin, defaultOrigin);
      break;
    }

    if (pageUrl == null) return const [];

    final pageUri = _buildF2MRequestUri(
      Uri.parse(pageUrl),
      useWebProxy: useWebProxy,
      region: region,
    );
    final pageResponse = await _sendF2MRequest(
      client: client,
      useWebProxy: useWebProxy,
      method: 'GET',
      uri: pageUri,
      timeout: const Duration(seconds: 12),
    );

    if (pageResponse.statusCode < 200 || pageResponse.statusCode >= 300) {
      return null;
    }

    return parseF2MDownloads(pageResponse.body);
  } catch (_) {
    return null;
  }
}

/// Fetches F2M download groups for [imdbId], trying [defaultOrigin] first and
/// falling back to base URLs listed at [sourcesUrl] if [defaultOrigin] fails.
///
/// On Web ([kIsWeb] or [useWebProxy] = `true`), F2M requests are routed through
/// the region's Cloudflare Worker (`f2m.parsaoo.ir` for `iran`,
/// `f2m.maybeparsa.top` otherwise). Native platforms connect directly and
/// transparently solve each mirror's Anubis proof-of-work challenge in-process,
/// keeping the resulting auth cookie for later requests.
Future<List<F2MSeasonGroup>> fetchF2MDownloadLinks(
  String imdbId, {
  String region = 'worldwide',
  bool? useWebProxy,
  ApiClient? client,
  String defaultOrigin = defaultF2MOrigin,
  String sourcesUrl = defaultF2MSourcesUrl,
}) async {
  if (imdbId.isEmpty) return [];
  final formattedId = imdbId.startsWith('tt') ? imdbId : 'tt$imdbId';
  final activeClient = client ?? apiClient;
  final normalizedDefault = _normalizeOrigin(defaultOrigin);
  final shouldProxyForWeb = useWebProxy ?? kIsWeb;

  final primaryResult = await _tryFetchF2MFromOrigin(
    origin: normalizedDefault,
    formattedId: formattedId,
    defaultOrigin: normalizedDefault,
    client: activeClient,
    useWebProxy: shouldProxyForWeb,
    region: region,
  );
  if (primaryResult != null) {
    return primaryResult;
  }

  try {
    final sourcesResponse = await activeClient.get(
      Uri.parse(sourcesUrl),
      timeout: const Duration(seconds: 8),
    );
    if (sourcesResponse.statusCode < 200 || sourcesResponse.statusCode >= 300) {
      return [];
    }

    final fallbackOrigins = parseF2MSourcesList(
      sourcesResponse.body,
      excludeOrigin: normalizedDefault,
    );

    for (final origin in fallbackOrigins) {
      final result = await _tryFetchF2MFromOrigin(
        origin: origin,
        formattedId: formattedId,
        defaultOrigin: normalizedDefault,
        client: activeClient,
        useWebProxy: shouldProxyForWeb,
        region: region,
      );
      if (result != null) {
        return result;
      }
    }
  } catch (_) {
    return [];
  }

  return [];
}
