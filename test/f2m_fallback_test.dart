@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:Mirarr/moviesPage/functions/f2m_parser.dart';
import 'package:Mirarr/services/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _utf8Html(String body) => http.Response(
      body,
      200,
      headers: const {'content-type': 'text/html; charset=utf-8'},
    );

const String _sampleF2MHtml = '''
<div id="downloads">
  <div class="download-list">
    <p class="title"><span>Download 1080p</span></p>
    <ul>
      <li>
        <span>کیفیت:</span> <span>1080p</span>
        <span>حجم:</span> <span>1.8 GB</span>
        <a class="btn-default" href="https://dl.example.com/movie-1080p.mkv">Direct Link</a>
      </li>
    </ul>
  </div>
</div>
''';

void main() {
  group('parseF2MSourcesList', () {
    test('parses CRLF/LF lines, strips trailing slashes, deduplicates, and excludes default origin', () {
      const raw =
          'https://www.nilfgaard.top/\r\n'
          '  \r\n'
          '# comment\n'
          'https://www.myf2ms.top/\r\n'
          'https://www.film2med.top\r\n'
          'https://www.myf2ms.top\n'
          'not-a-url\n';

      final result = parseF2MSourcesList(
        raw,
        excludeOrigin: defaultF2MOrigin,
      );

      expect(result, ['https://www.myf2ms.top', 'https://www.film2med.top']);
    });
  });

  group('fetchF2MDownloadLinks fallback resolution', () {
    test('uses default origin without fetching fallback list when default succeeds', () async {
      final requestedUrls = <String>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          requestedUrls.add(request.url.toString());
          if (request.url.toString() == '$defaultF2MOrigin/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': 'tt0816692', 'url': '/movie/interstellar'},
              ]),
              200,
            );
          }
          if (request.url.toString() == '$defaultF2MOrigin/movie/interstellar') {
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Not found', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks('0816692', client: client);
      expect(groups, hasLength(1));
      expect(groups.first.items.first.links.first.url,
          'https://dl.example.com/movie-1080p.mkv');
      expect(requestedUrls, isNot(contains(defaultF2MSourcesUrl)));
    });

    test('falls back to f2msources.txt when default fails and skips failing mirrors', () async {
      final requestedUrls = <String>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          requestedUrls.add(url);

          if (url.startsWith(defaultF2MOrigin)) {
            throw const SocketException('blocked');
          }
          if (url == defaultF2MSourcesUrl) {
            return http.Response(
              'https://www.myf2ms.top\r\nhttps://www.film2med.top\r\n',
              200,
            );
          }
          if (url == 'https://www.myf2ms.top/quick-search') {
            return http.Response('<html>Blocked</html>', 503);
          }
          if (url == 'https://www.film2med.top/quick-search') {
            return http.Response(
              jsonEncode([
                {
                  'imdb_id': 'tt0816692',
                  // Also verifies host rewriting if mirror returns old default origin.
                  'url': 'https://www.nilfgaard.top/movie/interstellar',
                },
              ]),
              200,
            );
          }
          if (url == 'https://www.film2med.top/movie/interstellar') {
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Not found', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks('tt0816692', client: client);
      expect(groups, hasLength(1));
      expect(groups.first.items.first.quality, '1080p');
      expect(requestedUrls, contains(defaultF2MSourcesUrl));
      expect(requestedUrls,
          contains('https://www.film2med.top/movie/interstellar'));
    });

    test('falls back when default returns non-JSON 200 HTML block page', () async {
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          if (url == '$defaultF2MOrigin/quick-search') {
            return http.Response('<html>Cloudflare challenge</html>', 200);
          }
          if (url == defaultF2MSourcesUrl) {
            return http.Response('https://www.myf2ms.top\n', 200);
          }
          if (url == 'https://www.myf2ms.top/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': 'tt0816692', 'url': '/movie/interstellar'},
              ]),
              200,
            );
          }
          if (url == 'https://www.myf2ms.top/movie/interstellar') {
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Not found', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks('tt0816692', client: client);
      expect(groups, hasLength(1));
      expect(groups.first.items.first.size, '1.8 GB');
    });

    test('returns empty list without fallback when default returns valid empty JSON list', () async {
      final requestedUrls = <String>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          requestedUrls.add(request.url.toString());
          if (request.url.toString() == '$defaultF2MOrigin/quick-search') {
            return http.Response('[]', 200);
          }
          return http.Response('Unexpected', 500);
        }),
      );

      final groups = await fetchF2MDownloadLinks('tt0816692', client: client);
      expect(groups, isEmpty);
      expect(requestedUrls, ['$defaultF2MOrigin/quick-search']);
    });

    test('returns empty list when default and all fallback sources fail', () async {
      final client = ApiClient.custom(
        MockClient((request) async {
          return http.Response('Down', 502);
        }),
      );

      final groups = await fetchF2MDownloadLinks('tt0816692', client: client);
      expect(groups, isEmpty);
    });
  });

  group('web-only worker routing', () {
    test('selects region-specific worker origins for web', () {
      expect(getF2MWebProxyOrigin('iran'), 'https://f2m.parsaoo.ir');
      expect(getF2MWebProxyOrigin('worldwide'), 'https://f2m.maybeparsa.top');
    });

    test('routes through f2m.parsaoo.ir when useWebProxy=true and region=iran', () async {
      final requestedUrls = <String>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          requestedUrls.add(url);

          if (url ==
              'https://f2m.parsaoo.ir/?url=${Uri.encodeQueryComponent('$defaultF2MOrigin/quick-search')}') {
            return http.Response(
              jsonEncode([
                {'imdb_id': 'tt0816692', 'url': '/movie/interstellar'},
              ]),
              200,
            );
          }
          if (url ==
              'https://f2m.parsaoo.ir/?url=${Uri.encodeQueryComponent('$defaultF2MOrigin/movie/interstellar')}') {
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Unexpected: $url', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        'tt0816692',
        region: 'iran',
        useWebProxy: true,
        client: client,
      );

      expect(groups, hasLength(1));
      expect(
        requestedUrls,
        everyElement(startsWith('https://f2m.parsaoo.ir/?url=')),
      );
    });

    test('routes through f2m.maybeparsa.top when useWebProxy=true and region=worldwide', () async {
      final requestedUrls = <String>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          requestedUrls.add(url);

          if (url ==
              'https://f2m.maybeparsa.top/?url=${Uri.encodeQueryComponent('$defaultF2MOrigin/quick-search')}') {
            return http.Response('Down', 503);
          }
          if (url == defaultF2MSourcesUrl) {
            return http.Response('https://www.myf2ms.top\n', 200);
          }
          if (url ==
              'https://f2m.maybeparsa.top/?url=${Uri.encodeQueryComponent('https://www.myf2ms.top/quick-search')}') {
            return http.Response(
              jsonEncode([
                {'imdb_id': 'tt0816692', 'url': '/movie/interstellar'},
              ]),
              200,
            );
          }
          if (url ==
              'https://f2m.maybeparsa.top/?url=${Uri.encodeQueryComponent('https://www.myf2ms.top/movie/interstellar')}') {
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Unexpected: $url', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        'tt0816692',
        region: 'worldwide',
        useWebProxy: true,
        client: client,
      );

      expect(groups, hasLength(1));
      expect(
        requestedUrls.where((u) => u != defaultF2MSourcesUrl),
        everyElement(startsWith('https://f2m.maybeparsa.top/?url=')),
      );
    });

    test('does not touch workers when useWebProxy=false even in iran region', () async {
      final requestedUrls = <String>[];
      final client = ApiClient.custom(
        MockClient((request) async {
          final url = request.url.toString();
          requestedUrls.add(url);
          if (url == '$defaultF2MOrigin/quick-search') {
            return http.Response(
              jsonEncode([
                {'imdb_id': 'tt0816692', 'url': '/movie/interstellar'},
              ]),
              200,
            );
          }
          if (url == '$defaultF2MOrigin/movie/interstellar') {
            return _utf8Html(_sampleF2MHtml);
          }
          return http.Response('Unexpected', 404);
        }),
      );

      final groups = await fetchF2MDownloadLinks(
        'tt0816692',
        region: 'iran',
        useWebProxy: false,
        client: client,
      );

      expect(groups, hasLength(1));
      expect(
        requestedUrls,
        everyElement(startsWith(defaultF2MOrigin)),
      );
    });
  });
}
